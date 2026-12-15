// HostRoom: one Durable Object per Mac (named by hostId).
//
// It holds the Mac's socket plus up to 4 phone sockets and forwards frames between them, using the
// WebSocket Hibernation API so an idle, connected Mac costs ~nothing. Storage holds only the host's
// public key, the last host/TURN timestamps (replay guards), when the Mac was last seen, and the
// device deny list. All of it is deleted once the Mac has been gone for ROOM_TTL_MS.
//
// Relay <-> Mac framing (text JSON, see server/PROTOCOL.md):
//   relay -> Mac: {"t":"open","cid","deviceId"} {"t":"msg","cid","d"} {"t":"close","cid"}
//   Mac -> relay: {"t":"msg","cid","d"} {"t":"close","cid"} {"t":"revoke","deviceId"} {"t":"ping"}
// Phone <-> relay: raw text frames (WireMessage JSON), exactly as on a direct connection.

import { DurableObject } from "cloudflare:workers";
import { MAX_TICKET_LIFETIME_MS, b64urlDecode, isDeviceId, parseTicket, verifyTicketSignature } from "./auth";
import type { Env } from "./index";

const MiB = 1024 * 1024;
const DAY_MS = 86_400_000;

export const MAX_FRAME_BYTES = MiB; // 1 MiB per frame
export const MAX_PHONES = 4;
const IDLE_PHONE_MS = 10 * 60_000; // phones with no traffic for 10 min are closed
const IDLE_CHECK_MS = 60_000;
const TOUCH_EVERY_MS = 30_000; // how often we persist a phone's lastSeen (cheap, but not per frame)

/**
 * A room's storage is deleted once its Mac has been gone this long (and no revocation is still in
 * force, see wipeTime). 30 days: a Mac that's been off for a month reconnects and re-registers its
 * key without noticing, while rooms of abandoned or throwaway identities don't stay forever.
 */
export const DEFAULT_ROOM_TTL_MS = 30 * DAY_MS;
/** At most this many revoked devices per room; a new revocation evicts the one closest to expiring. */
export const MAX_REVOKED = 64;

/**
 * Throughput caps on relayed frames (token buckets: a sustained rate plus a burst). Bytes are UTF-16
 * code units of the frame, which equals bytes for the ASCII JSON/base64 the apps send.
 *
 * Sizing: the heaviest real stream is the relayed screen, H.264 at ~2.5 Mbps and 30 fps. It is
 * base64'd inside the sealed SessionMessage and the sealed box is base64'd again in the WireMessage,
 * so ~4.5 Mbps (~0.55 MiB/s) on the wire, plus ~0.45 Mbps of 16 kHz PCM voice the other way. JPEG
 * glance frames (1600 px, up to 4 fps) can reach ~2 MiB/s on a busy screen. Messages: 30 video
 * frames + 30 acks + 25 voice chunks + input events is ~100-200 per second.
 *
 * Phone: 4 MiB/s (~33 Mbps) sustained, 32 MiB burst, 500 msgs/s, 5000 burst; that's ~7x the relayed
 * video and 2x the worst glance case. Room (all sockets together, so it also bounds a Mac that
 * reconnects phones or spams the relay itself): twice that. Bursts are at most 10 s of the rate, so
 * losing a bucket when the object hibernates (only after ~10 s of silence) gives nothing away.
 */
export interface Limit {
  bytesPerSec: number;
  burstBytes: number;
  msgsPerSec: number;
  burstMsgs: number;
}
export const PHONE_LIMIT: Limit = { bytesPerSec: 4 * MiB, burstBytes: 32 * MiB, msgsPerSec: 500, burstMsgs: 5000 };
export const ROOM_LIMIT: Limit = { bytesPerSec: 8 * MiB, burstBytes: 64 * MiB, msgsPerSec: 1000, burstMsgs: 10_000 };

// Close codes sent to sockets.
const CLOSE = {
  normal: 1000,
  unsupported: 1003, // binary frame
  tooBig: 1009,
  replaced: 4000, // host: another connection for the same hostId took over
  hostOffline: 4001, // phone: the Mac went away
  revoked: 4003, // phone: the Mac revoked this device
  idle: 4008, // phone: no traffic for 10 min
  rateLimited: 4029, // phone or host: throughput cap exceeded
} as const;

// Per-socket state that survives hibernation (ws.serializeAttachment, max 2 KiB).
type HostAttachment = { role: "host"; sid: string };
type PhoneAttachment = {
  role: "phone";
  sid: string; // host session this phone belongs to
  cid: string;
  deviceId: string;
  lastSeen: number;
  closed?: boolean; // the relay already closed it and told the Mac
};
type Attachment = HostAttachment | PhoneAttachment;

// Messages the Mac may send.
type HostFrame =
  | { t: "msg"; cid: string; d: string }
  | { t: "close"; cid: string }
  | { t: "revoke"; deviceId: string };

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json", "Cache-Control": "private, no-store" } });

const utf8 = new TextEncoder();
/** UTF-8 byte length of s, without encoding unless it is close to the limit. */
function overLimit(s: string, limit = MAX_FRAME_BYTES): boolean {
  if (s.length * 3 <= limit) return false;
  if (s.length > limit) return true;
  return utf8.encode(s).length > limit;
}

/** Close a socket, ignoring "already closed" errors. */
function safeClose(ws: WebSocket, code: number, reason: string) {
  try {
    ws.close(code, reason);
  } catch {}
}

function safeSend(ws: WebSocket, data: string) {
  try {
    ws.send(data);
  } catch {}
}

/** Token bucket over bytes and messages. In memory only (see the note on PHONE_LIMIT). */
class Bucket {
  private bytes: number;
  private msgs: number;
  private at = Date.now();
  constructor(private readonly limit: Limit) {
    this.bytes = limit.burstBytes;
    this.msgs = limit.burstMsgs;
  }
  /** Charges one message of `size` bytes. False once either budget is overdrawn. */
  take(size: number, now = Date.now()): boolean {
    const dt = Math.max(0, now - this.at) / 1000;
    this.at = now;
    const l = this.limit;
    this.bytes = Math.min(l.burstBytes, this.bytes + dt * l.bytesPerSec) - size;
    this.msgs = Math.min(l.burstMsgs, this.msgs + dt * l.msgsPerSec) - 1;
    return this.bytes >= 0 && this.msgs >= 0;
  }
}

export class HostRoom extends DurableObject<Env> {
  private readonly roomBucket = new Bucket(ROOM_LIMIT);
  private readonly phoneBuckets = new Map<string, Bucket>();

  constructor(ctx: DurableObjectState, env: Env) {
    super(ctx, env);
    // Answer the Mac's keepalive without waking the object.
    ctx.setWebSocketAutoResponse(new WebSocketRequestResponsePair('{"t":"ping"}', '{"t":"pong"}'));
  }

  // ---------------------------------------------------------------------------------------------
  // HTTP entry points (called only by the Worker, after cheap checks there).

  async fetch(request: Request): Promise<Response> {
    const path = new URL(request.url).pathname;
    if (path === "/host") return this.acceptHost(request);
    if (path === "/connect") return this.acceptPhone(request);
    if (path === "/verify") {
      const auth = await this.authorizeTicket(request.headers.get("X-Otoni-HostId")!, request.headers.get("X-Otoni-Ticket") ?? "");
      return "error" in auth ? json({ error: auth.error }, auth.status) : json({ online: this.host() !== null });
    }
    if (path === "/turn") return this.authorizeHostTurn(request);
    return json({ error: "not found" }, 404);
  }

  /** The Mac connects. The Worker has already verified its signature (and hence the hostId). */
  private async acceptHost(request: Request): Promise<Response> {
    const pk = request.headers.get("X-Otoni-Pk")!;
    const ts = Number(request.headers.get("X-Otoni-Ts"));

    // Replay guard: each host connection must use a newer timestamp than the last one.
    const lastTs = (await this.ctx.storage.get<number>("lastHostTs")) ?? 0;
    if (ts <= lastTs) return json({ error: "stale timestamp (replayed?)" }, 401);
    await this.ctx.storage.put({ pk, lastHostTs: ts, hostSeen: Date.now() });

    // A new Mac connection replaces any old one, together with its phones.
    for (const old of this.ctx.getWebSockets("host")) {
      const sid = (old.deserializeAttachment() as HostAttachment).sid;
      for (const ws of this.ctx.getWebSockets(`sid:${sid}`)) this.dropPhone(ws, CLOSE.hostOffline, "host reconnected", false);
      safeClose(old, CLOSE.replaced, "replaced by a newer connection");
    }

    const [client, server] = Object.values(new WebSocketPair());
    const attachment: HostAttachment = { role: "host", sid: crypto.randomUUID() };
    this.ctx.acceptWebSocket(server, ["host"]);
    server.serializeAttachment(attachment);
    // Heartbeat: while the Mac is connected the alarm records that it was seen (see alarm()).
    await this.ensureAlarm(Date.now() + this.heartbeatMs());
    return new Response(null, { status: 101, webSocket: client });
  }

  /** A phone connects with a host-signed ticket. */
  private async acceptPhone(request: Request): Promise<Response> {
    const auth = await this.authorizeTicket(request.headers.get("X-Otoni-HostId")!, request.headers.get("X-Otoni-Ticket") ?? "");
    if ("error" in auth) return json({ error: auth.error }, auth.status);

    const host = this.host();
    if (!host) return json({ error: "host offline" }, 503);
    if (this.openPhones().length >= MAX_PHONES) return json({ error: "too many phones" }, 429);

    const hostAtt = host.deserializeAttachment() as HostAttachment;
    const cid = crypto.randomUUID();
    const attachment: PhoneAttachment = { role: "phone", sid: hostAtt.sid, cid, deviceId: auth.deviceId, lastSeen: Date.now() };
    const [client, server] = Object.values(new WebSocketPair());
    this.ctx.acceptWebSocket(server, ["phone", `cid:${cid}`, `dev:${auth.deviceId}`, `sid:${hostAtt.sid}`]);
    server.serializeAttachment(attachment);
    host.send(JSON.stringify({ t: "open", cid, deviceId: auth.deviceId }));

    // Make sure the idle sweep runs soon (an existing heartbeat/cleanup alarm may be further out).
    await this.ensureAlarm(Date.now() + IDLE_CHECK_MS);
    return new Response(null, { status: 101, webSocket: client });
  }

  /** Full ticket check: shape/expiry (again), signature with the stored host key, and the deny list. */
  private async authorizeTicket(hostId: string, ticket: string): Promise<{ deviceId: string } | { error: string; status: number }> {
    const pk = await this.ctx.storage.get<string>("pk");
    // Same answer as a bad signature, so a probe can't tell whether a Mac ID is registered.
    if (!pk) return { error: "bad ticket signature", status: 401 };
    // Rooms created before cleanup existed have no alarm; give them one so they get cleaned up too.
    await this.ensureAlarm(Date.now() + this.ttlMs());
    const parsed = parseTicket(ticket, hostId);
    if ("error" in parsed) return { error: parsed.error, status: 401 };
    if (!(await verifyTicketSignature(parsed, b64urlDecode(pk)!))) return { error: "bad ticket signature", status: 401 };

    const revokedUntil = await this.ctx.storage.get<number>(`revoked:${parsed.claims.deviceId}`);
    if (revokedUntil !== undefined) {
      if (revokedUntil > Date.now()) return { error: "device revoked", status: 403 };
      await this.ctx.storage.delete(`revoked:${parsed.claims.deviceId}`); // entry outlived every ticket
    }
    return { deviceId: parsed.claims.deviceId };
  }

  /**
   * POST /v1/turn with a host signature. The Worker has checked the "otoni-relay-turn|…" signature
   * (so hash(pk) == this room's hostId); here we require that Mac to be connected right now and the
   * timestamp to be newer than its last host connection and last TURN request.
   */
  private async authorizeHostTurn(request: Request): Promise<Response> {
    const ts = Number(request.headers.get("X-Otoni-Ts"));
    if (!this.host()) return json({ error: "host not connected" }, 401);
    const last = await this.ctx.storage.get<number>(["lastHostTs", "lastTurnTs"]);
    if (ts <= Math.max(last.get("lastHostTs") ?? 0, last.get("lastTurnTs") ?? 0)) {
      return json({ error: "stale timestamp (replayed?)" }, 401);
    }
    await this.ctx.storage.put("lastTurnTs", ts);
    return json({ ok: true });
  }

  // ---------------------------------------------------------------------------------------------
  // Hibernation API handlers.

  async webSocketMessage(ws: WebSocket, message: string | ArrayBuffer) {
    const att = ws.deserializeAttachment() as Attachment;
    if (att.role === "phone") return this.fromPhone(ws, att, message);
    return this.fromHost(ws, message);
  }

  async webSocketClose(ws: WebSocket, code: number, reason: string) {
    // Complete the close handshake (a no-op if the runtime already did it).
    safeClose(ws, code === 1005 || code === 1006 ? CLOSE.normal : code, reason);
    await this.onGone(ws);
  }

  async webSocketError(ws: WebSocket) {
    await this.onGone(ws);
  }

  /**
   * One alarm does three jobs:
   * - idle sweep: close phones that have been silent for 10 minutes (every minute while phones are open);
   * - heartbeat: while the Mac is connected, record that it was seen (daily) so cleanup never counts
   *   from a stale time, even if a disconnect was never reported;
   * - cleanup: once there are no sockets and the Mac has been gone for the TTL, delete all storage.
   */
  async alarm() {
    const now = Date.now();
    for (const ws of this.openPhones()) {
      const att = ws.deserializeAttachment() as PhoneAttachment;
      const autoResp = this.ctx.getWebSocketAutoResponseTimestamp(ws)?.getTime() ?? 0;
      if (now - Math.max(att.lastSeen, autoResp) > IDLE_PHONE_MS) this.dropPhone(ws, CLOSE.idle, "idle");
    }
    const phonesOpen = this.openPhones().length > 0;

    if (this.host()) {
      await this.ctx.storage.put("hostSeen", now);
      await this.ctx.storage.setAlarm(now + (phonesOpen ? IDLE_CHECK_MS : this.heartbeatMs()));
      return;
    }
    if (phonesOpen) {
      await this.ctx.storage.setAlarm(now + IDLE_CHECK_MS);
      return;
    }

    const wipeAt = await this.wipeTime();
    if (wipeAt > now) {
      await this.ctx.storage.setAlarm(wipeAt);
      return;
    }
    // Nothing is connected (checked above; storage awaits keep other events out until we're done).
    await this.ctx.storage.deleteAlarm();
    await this.ctx.storage.deleteAll();
  }

  // ---------------------------------------------------------------------------------------------
  // Forwarding.

  private fromPhone(ws: WebSocket, att: PhoneAttachment, message: string | ArrayBuffer) {
    if (typeof message !== "string") return this.dropPhone(ws, CLOSE.unsupported, "text frames only");
    if (overLimit(message)) return this.dropPhone(ws, CLOSE.tooBig, "frame larger than 1 MiB");
    if (!this.phoneBucket(att.cid).take(message.length)) return this.dropPhone(ws, CLOSE.rateLimited, "phone rate limit exceeded");
    if (!this.roomBucket.take(message.length)) return this.dropPhone(ws, CLOSE.rateLimited, "relay rate limit exceeded");
    const host = this.hostFor(att);
    if (!host) return this.dropPhone(ws, CLOSE.hostOffline, "host offline", false);
    this.touch(ws, att);
    host.send(JSON.stringify({ t: "msg", cid: att.cid, d: message }));
  }

  private fromHost(ws: WebSocket, message: string | ArrayBuffer) {
    const size = typeof message === "string" ? message.length : message.byteLength;
    let frame: HostFrame | null = null;
    if (typeof message === "string") {
      try {
        frame = JSON.parse(message);
      } catch {}
    }
    const phone = frame?.t === "msg" ? this.phone(frame.cid) : null;
    // Every frame the Mac sends counts, including junk; blame the phone it's for when there is one.
    if (!this.roomBucket.take(size)) {
      if (phone) return this.dropPhone(phone, CLOSE.rateLimited, "relay rate limit exceeded");
      return this.closeHost(ws, CLOSE.rateLimited, "relay rate limit exceeded");
    }
    // The Mac only speaks JSON text; ignore anything else.
    switch (frame?.t) {
      case "msg": {
        if (typeof frame.d !== "string") return;
        if (!phone) return this.sendToHost({ t: "close", cid: frame.cid }); // stale cid: tell the Mac it's gone
        if (overLimit(frame.d)) return this.dropPhone(phone, CLOSE.tooBig, "frame larger than 1 MiB");
        const att = phone.deserializeAttachment() as PhoneAttachment;
        if (!this.phoneBucket(att.cid).take(frame.d.length)) return this.dropPhone(phone, CLOSE.rateLimited, "phone rate limit exceeded");
        this.touch(phone, att);
        phone.send(frame.d);
        return;
      }
      case "close": {
        const target = this.phone(frame.cid);
        if (target) this.dropPhone(target, CLOSE.normal, "closed by host", false); // the Mac already knows
        return;
      }
      case "revoke": {
        if (!isDeviceId(frame.deviceId)) return; // tickets can't carry any other deviceId
        this.ctx.waitUntil(this.storeRevocation(frame.deviceId));
        for (const p of this.ctx.getWebSockets(`dev:${frame.deviceId}`)) this.dropPhone(p, CLOSE.revoked, "device revoked");
        return;
      }
    }
  }

  /**
   * Keeps the entry until every ticket the Mac could have issued for this device has expired. The list
   * is capped so a room can't grow without bound: expired entries are pruned, and past MAX_REVOKED the
   * entries closest to expiring are evicted (a real Mac has a handful of phones).
   */
  private async storeRevocation(deviceId: string) {
    const now = Date.now();
    const key = `revoked:${deviceId}`;
    const entries = await this.ctx.storage.list<number>({ prefix: "revoked:" });
    const drop: string[] = [];
    const live: [string, number][] = [];
    for (const [k, until] of entries) {
      if (k === key) continue; // rewritten below
      if (until <= now) drop.push(k);
      else live.push([k, until]);
    }
    live.sort((a, b) => a[1] - b[1]);
    for (let i = 0; i < live.length - (MAX_REVOKED - 1); i++) drop.push(live[i][0]);
    for (let i = 0; i < drop.length; i += 128) await this.ctx.storage.delete(drop.slice(i, i + 128));
    await this.ctx.storage.put(key, now + MAX_TICKET_LIFETIME_MS);
  }

  /** A socket closed or errored: a phone leaving notifies the Mac; the Mac leaving drops its phones. */
  private async onGone(ws: WebSocket) {
    const att = ws.deserializeAttachment() as Attachment | null;
    if (!att) return;
    if (att.role === "phone") {
      this.phoneBuckets.delete(att.cid);
      if (att.closed) return;
      try {
        ws.serializeAttachment({ ...att, closed: true }); // error + close events can both fire
      } catch {}
      this.sendToHost({ t: "close", cid: att.cid }, att.sid);
    } else {
      for (const phone of this.ctx.getWebSockets(`sid:${att.sid}`)) this.dropPhone(phone, CLOSE.hostOffline, "host offline", false);
      if (this.host()) return; // replaced by a newer connection
      // Start the cleanup clock from now. (The heartbeat alarm is normally already set; this is a fallback.)
      await this.ctx.storage.put("hostSeen", Date.now());
      await this.ensureAlarm(Date.now() + this.ttlMs());
    }
  }

  // ---------------------------------------------------------------------------------------------
  // Small helpers.

  private host(): WebSocket | null {
    return this.ctx.getWebSockets("host").find((ws) => ws.readyState === WebSocket.OPEN) ?? null;
  }

  private phone(cid: unknown): WebSocket | null {
    if (typeof cid !== "string") return null;
    return this.ctx.getWebSockets(`cid:${cid}`).find((ws) => ws.readyState === WebSocket.OPEN) ?? null;
  }

  private openPhones(): WebSocket[] {
    return this.ctx.getWebSockets("phone").filter((ws) => ws.readyState === WebSocket.OPEN);
  }

  /** The open host socket, if it belongs to session `sid` (phones are tied to one host session). */
  private hostFor(att: { sid: string }): WebSocket | null {
    const host = this.host();
    return host && (host.deserializeAttachment() as HostAttachment).sid === att.sid ? host : null;
  }

  private sendToHost(frame: object, sid?: string) {
    const host = sid === undefined ? this.host() : this.hostFor({ sid });
    if (host) safeSend(host, JSON.stringify(frame));
  }

  /**
   * Close a phone socket from the relay side. Unless the Mac caused it, the Mac gets exactly one
   * {"t":"close","cid"}; the `closed` mark stops webSocketClose from sending a second one.
   */
  private dropPhone(ws: WebSocket, code: number, reason: string, notifyHost = true) {
    const att = ws.deserializeAttachment() as PhoneAttachment;
    if (att.closed) return;
    ws.serializeAttachment({ ...att, closed: true });
    this.phoneBuckets.delete(att.cid);
    safeClose(ws, code, reason);
    if (notifyHost) this.sendToHost({ t: "close", cid: att.cid }, att.sid);
  }

  /** Close the Mac's socket from the relay side, together with its phones. */
  private closeHost(ws: WebSocket, code: number, reason: string) {
    const { sid } = ws.deserializeAttachment() as HostAttachment;
    for (const phone of this.ctx.getWebSockets(`sid:${sid}`)) this.dropPhone(phone, CLOSE.hostOffline, "host offline", false);
    safeClose(ws, code, reason);
  }

  private phoneBucket(cid: string): Bucket {
    let b = this.phoneBuckets.get(cid);
    if (!b) this.phoneBuckets.set(cid, (b = new Bucket(PHONE_LIMIT)));
    return b;
  }

  /** Record phone activity for the idle sweep, at most every 30 s. */
  private touch(ws: WebSocket, att: PhoneAttachment) {
    const now = Date.now();
    if (now - att.lastSeen > TOUCH_EVERY_MS) ws.serializeAttachment({ ...att, lastSeen: now });
  }

  /** Sets the alarm to `at` unless one is already due sooner. */
  private async ensureAlarm(at: number) {
    const current = await this.ctx.storage.getAlarm();
    if (current === null || current > at) await this.ctx.storage.setAlarm(at);
  }

  private ttlMs(): number {
    const v = Number(this.env.ROOM_TTL_MS);
    return Number.isFinite(v) && v > 0 ? v : DEFAULT_ROOM_TTL_MS;
  }

  /**
   * How often a connected Mac's presence is recorded: daily. Only matters if a disconnect is never
   * reported to onGone; then the cleanup clock starts at most a day early, and revocations are still
   * protected by wipeTime.
   */
  private heartbeatMs(): number {
    return DAY_MS;
  }

  /**
   * When storage may be deleted: TTL after the Mac was last seen, but never before a revocation
   * lapses. (A revocation is written while the Mac is connected and lasts 31 days, so with a 30-day
   * TTL it can outlive the Mac's last visit by a day; deleting it early would let a revoked phone's
   * last ticket work again if the Mac came back.)
   */
  private async wipeTime(): Promise<number> {
    const seen = await this.ctx.storage.get<number>(["hostSeen", "lastHostTs"]);
    let at = Math.max(seen.get("hostSeen") ?? 0, seen.get("lastHostTs") ?? 0) + this.ttlMs();
    for (const until of (await this.ctx.storage.list<number>({ prefix: "revoked:" })).values()) at = Math.max(at, until);
    return at;
  }
}
