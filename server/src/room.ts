// HostRoom: one Durable Object per Mac (named by hostId).
//
// It holds the Mac's socket plus up to 4 phone sockets and forwards frames between them, using the
// WebSocket Hibernation API so an idle, connected Mac costs ~nothing. Storage holds only the host's
// public key, the last host timestamp (replay guard) and the device deny list.
//
// Relay <-> Mac framing (text JSON, see server/PROTOCOL.md):
//   relay -> Mac: {"t":"open","cid","deviceId"} {"t":"msg","cid","d"} {"t":"close","cid"}
//   Mac -> relay: {"t":"msg","cid","d"} {"t":"close","cid"} {"t":"revoke","deviceId"} {"t":"ping"}
// Phone <-> relay: raw text frames (WireMessage JSON), exactly as on a direct connection.

import { DurableObject } from "cloudflare:workers";
import { MAX_TICKET_LIFETIME_MS, b64urlDecode, parseTicket, verifyTicketSignature } from "./auth";
import type { Env } from "./index";

export const MAX_FRAME_BYTES = 1024 * 1024; // 1 MiB per frame
export const MAX_PHONES = 4;
const IDLE_PHONE_MS = 10 * 60_000; // phones with no traffic for 10 min are closed
const IDLE_CHECK_MS = 60_000;
const TOUCH_EVERY_MS = 30_000; // how often we persist a phone's lastSeen (cheap, but not per frame)

// Close codes sent to sockets.
const CLOSE = {
  normal: 1000,
  unsupported: 1003, // binary frame
  tooBig: 1009,
  replaced: 4000, // host: another connection for the same hostId took over
  hostOffline: 4001, // phone: the Mac went away
  revoked: 4003, // phone: the Mac revoked this device
  idle: 4008, // phone: no traffic for 10 min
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

export class HostRoom extends DurableObject<Env> {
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
    return json({ error: "not found" }, 404);
  }

  /** The Mac connects. The Worker has already verified its signature (and hence the hostId). */
  private async acceptHost(request: Request): Promise<Response> {
    const pk = request.headers.get("X-Otoni-Pk")!;
    const ts = Number(request.headers.get("X-Otoni-Ts"));

    // Replay guard: each host connection must use a newer timestamp than the last one.
    const lastTs = (await this.ctx.storage.get<number>("lastHostTs")) ?? 0;
    if (ts <= lastTs) return json({ error: "stale timestamp (replayed?)" }, 401);
    await this.ctx.storage.put({ pk, lastHostTs: ts });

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

    // Start the idle sweep if it isn't running.
    if ((await this.ctx.storage.getAlarm()) === null) await this.ctx.storage.setAlarm(Date.now() + IDLE_CHECK_MS);
    return new Response(null, { status: 101, webSocket: client });
  }

  /** Full ticket check: shape/expiry (again), signature with the stored host key, and the deny list. */
  private async authorizeTicket(hostId: string, ticket: string): Promise<{ deviceId: string } | { error: string; status: number }> {
    const pk = await this.ctx.storage.get<string>("pk");
    // Same answer as a bad signature, so a probe can't tell whether a Mac ID is registered.
    if (!pk) return { error: "bad ticket signature", status: 401 };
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

  // ---------------------------------------------------------------------------------------------
  // Hibernation API handlers.

  async webSocketMessage(ws: WebSocket, message: string | ArrayBuffer) {
    const att = ws.deserializeAttachment() as Attachment;
    if (att.role === "phone") return this.fromPhone(ws, att, message);
    return this.fromHost(message);
  }

  async webSocketClose(ws: WebSocket, code: number, reason: string) {
    // Complete the close handshake (a no-op if the runtime already did it).
    safeClose(ws, code === 1005 || code === 1006 ? CLOSE.normal : code, reason);
    this.onGone(ws);
  }

  async webSocketError(ws: WebSocket) {
    this.onGone(ws);
  }

  /** Idle sweep: close phones that have been silent for 10 minutes. */
  async alarm() {
    const now = Date.now();
    for (const ws of this.openPhones()) {
      const att = ws.deserializeAttachment() as PhoneAttachment;
      const autoResp = this.ctx.getWebSocketAutoResponseTimestamp(ws)?.getTime() ?? 0;
      if (now - Math.max(att.lastSeen, autoResp) > IDLE_PHONE_MS) this.dropPhone(ws, CLOSE.idle, "idle");
    }
    if (this.openPhones().length > 0) await this.ctx.storage.setAlarm(now + IDLE_CHECK_MS);
  }

  // ---------------------------------------------------------------------------------------------
  // Forwarding.

  private fromPhone(ws: WebSocket, att: PhoneAttachment, message: string | ArrayBuffer) {
    if (typeof message !== "string") return this.dropPhone(ws, CLOSE.unsupported, "text frames only");
    if (overLimit(message)) return this.dropPhone(ws, CLOSE.tooBig, "frame larger than 1 MiB");
    const host = this.hostFor(att);
    if (!host) return this.dropPhone(ws, CLOSE.hostOffline, "host offline", false);
    this.touch(ws, att);
    host.send(JSON.stringify({ t: "msg", cid: att.cid, d: message }));
  }

  private fromHost(message: string | ArrayBuffer) {
    if (typeof message !== "string") return; // the Mac only speaks JSON text; ignore anything else
    let frame: HostFrame;
    try {
      frame = JSON.parse(message);
    } catch {
      return;
    }
    switch (frame?.t) {
      case "msg": {
        if (typeof frame.d !== "string") return;
        const phone = this.phone(frame.cid);
        if (!phone) return this.sendToHost({ t: "close", cid: frame.cid }); // stale cid: tell the Mac it's gone
        if (overLimit(frame.d)) return this.dropPhone(phone, CLOSE.tooBig, "frame larger than 1 MiB");
        this.touch(phone, phone.deserializeAttachment() as PhoneAttachment);
        phone.send(frame.d);
        return;
      }
      case "close": {
        const phone = this.phone(frame.cid);
        if (phone) this.dropPhone(phone, CLOSE.normal, "closed by host", false); // the Mac already knows
        return;
      }
      case "revoke": {
        if (typeof frame.deviceId !== "string" || frame.deviceId.length > 64) return;
        // Keep the entry until every ticket the Mac could have issued for this device has expired.
        this.ctx.waitUntil(this.ctx.storage.put(`revoked:${frame.deviceId}`, Date.now() + MAX_TICKET_LIFETIME_MS));
        for (const phone of this.ctx.getWebSockets(`dev:${frame.deviceId}`)) this.dropPhone(phone, CLOSE.revoked, "device revoked");
        return;
      }
    }
  }

  /** A socket closed or errored: a phone leaving notifies the Mac; the Mac leaving drops its phones. */
  private onGone(ws: WebSocket) {
    const att = ws.deserializeAttachment() as Attachment | null;
    if (!att) return;
    if (att.role === "phone") {
      if (att.closed) return;
      try {
        ws.serializeAttachment({ ...att, closed: true }); // error + close events can both fire
      } catch {}
      this.sendToHost({ t: "close", cid: att.cid }, att.sid);
    } else {
      for (const phone of this.ctx.getWebSockets(`sid:${att.sid}`)) this.dropPhone(phone, CLOSE.hostOffline, "host offline", false);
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
    safeClose(ws, code, reason);
    if (notifyHost) this.sendToHost({ t: "close", cid: att.cid }, att.sid);
  }

  /** Record phone activity for the idle sweep, at most every 30 s. */
  private touch(ws: WebSocket, att: PhoneAttachment) {
    const now = Date.now();
    if (now - att.lastSeen > TOUCH_EVERY_MS) ws.serializeAttachment({ ...att, lastSeen: now });
  }
}
