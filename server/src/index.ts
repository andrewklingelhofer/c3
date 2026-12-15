// Otoni relay Worker: stateless router in front of one HostRoom Durable Object per Mac.
//
//   GET  /v1/host/:hostId?pk=&ts=&sig=      Mac WebSocket (host signature)
//   GET  /v1/connect/:hostId                phone WebSocket (host-signed device ticket)
//   GET  /v1/status/:hostId                 {online}, ticket auth (Authorization: Ticket <t>)
//   POST /v1/turn                           {iceServers}, ticket auth or TURN host signature (?pk=&ts=&sig=)
//
// Cheap checks (format, timestamps, ticket expiry/hostId) happen here so junk never wakes a Durable
// Object. Checks that need the stored host key (ticket signatures, deny list) happen in the DO.

import { b64urlDecode, isHostId, parseTicket, ticketFrom, verifyHostSignature, hostIdFromPublicKey } from "./auth";

export { HostRoom } from "./room";

export interface Env {
  HOST_ROOM: DurableObjectNamespace;
  /** Workers Rate Limiting binding (per-IP connect limit). Optional so local tools work without it. */
  CONNECT_LIMITER?: RateLimit;
  /** Cloudflare Realtime TURN key (set with `wrangler secret put`). */
  TURN_KEY_ID?: string;
  TURN_KEY_API_TOKEN?: string;
  /**
   * Optional override (milliseconds) for how long a room's storage is kept after its Mac was last
   * seen. Default 30 days; the tests set a few seconds. See DEFAULT_ROOM_TTL_MS in room.ts.
   */
  ROOM_TTL_MS?: string;
}

const TURN_TTL_S = 3600;

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json", "Cache-Control": "private, no-store" } });

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    const url = new URL(request.url);
    const [, v1, route, hostId, ...rest] = url.pathname.split("/");
    if (v1 !== "v1" || rest.length > 0) return json({ error: "not found" }, 404);

    // Per-IP rate limit on every API call (approximate, per Cloudflare location).
    if (env.CONNECT_LIMITER) {
      const ip = request.headers.get("CF-Connecting-IP") ?? "unknown";
      if (!(await env.CONNECT_LIMITER.limit({ key: ip })).success) return json({ error: "rate limited" }, 429);
    }

    if (route === "turn" && hostId === undefined) {
      if (request.method !== "POST") return json({ error: "method not allowed" }, 405);
      return turn(request, url, env);
    }
    if (!hostId || !isHostId(hostId)) return json({ error: "not found" }, 404);
    const room = env.HOST_ROOM.get(env.HOST_ROOM.idFromName(hostId));

    switch (route) {
      case "host": {
        if (request.headers.get("Upgrade")?.toLowerCase() !== "websocket") return json({ error: "expected WebSocket" }, 426);
        const auth = await verifyHostSignature(hostId, url.searchParams, "host");
        if (!auth.ok) return json({ error: auth.error }, 401);
        return room.fetch(internal("/host", request, hostId, { "X-Otoni-Pk": url.searchParams.get("pk")!, "X-Otoni-Ts": String(auth.ts) }));
      }
      case "connect": {
        if (request.headers.get("Upgrade")?.toLowerCase() !== "websocket") return json({ error: "expected WebSocket" }, 426);
        const ticket = ticketFrom(request) ?? "";
        const parsed = parseTicket(ticket, hostId);
        if ("error" in parsed) return json({ error: parsed.error }, 401);
        return room.fetch(internal("/connect", request, hostId, { "X-Otoni-Ticket": ticket }));
      }
      case "status": {
        if (request.method !== "GET") return json({ error: "method not allowed" }, 405);
        const ticket = ticketFrom(request) ?? "";
        const parsed = parseTicket(ticket, hostId);
        if ("error" in parsed) return json({ error: parsed.error }, 401);
        return room.fetch(internal("/verify", request, hostId, { "X-Otoni-Ticket": ticket }));
      }
    }
    return json({ error: "not found" }, 404);
  },
} satisfies ExportedHandler<Env>;

/** Builds the request forwarded to the Durable Object (keeps the WebSocket upgrade headers). */
function internal(path: string, request: Request, hostId: string, extra: Record<string, string>): Request {
  const headers = new Headers(request.headers);
  headers.delete("Authorization");
  headers.set("X-Otoni-HostId", hostId);
  for (const [k, v] of Object.entries(extra)) headers.set(k, v);
  return new Request(`https://room${path}`, { method: "GET", headers });
}

/** POST /v1/turn: short-lived Cloudflare Realtime TURN credentials for ticket holders or the Mac. */
async function turn(request: Request, url: URL, env: Env): Promise<Response> {
  // Authenticate: a phone ticket (verified by the host's DO, which knows the key) or a host signature.
  const ticket = ticketFrom(request);
  if (ticket) {
    const claims = b64urlDecode(ticket.split(".")[0] ?? "");
    let hostId = "";
    try {
      hostId = claims ? String(JSON.parse(new TextDecoder().decode(claims)).hostId) : "";
    } catch {}
    const parsed = isHostId(hostId) ? parseTicket(ticket, hostId) : { error: "malformed ticket" };
    if ("error" in parsed) return json({ error: parsed.error }, 401);
    const room = env.HOST_ROOM.get(env.HOST_ROOM.idFromName(hostId));
    const verdict = await room.fetch(internal("/verify", request, hostId, { "X-Otoni-Ticket": ticket }));
    if (!verdict.ok) return verdict;
  } else {
    const pk = b64urlDecode(url.searchParams.get("pk") ?? "");
    if (!pk || pk.length !== 32) return json({ error: "missing ticket or host signature" }, 401);
    // Signs "otoni-relay-turn|…", never the /v1/host string, so neither signature works for the other.
    const hostId = await hostIdFromPublicKey(pk);
    const auth = await verifyHostSignature(hostId, url.searchParams, "turn");
    if (!auth.ok) return json({ error: auth.error }, 401);
    // The room checks that this key is the Mac that's connected right now, and that ts is newer than
    // its last host connection and last TURN request (replay guard).
    const room = env.HOST_ROOM.get(env.HOST_ROOM.idFromName(hostId));
    const verdict = await room.fetch(
      internal("/turn", request, hostId, { "X-Otoni-Pk": url.searchParams.get("pk")!, "X-Otoni-Ts": String(auth.ts) }),
    );
    if (!verdict.ok) return verdict;
  }

  if (!env.TURN_KEY_ID || !env.TURN_KEY_API_TOKEN) {
    return json({ error: "TURN not configured" }, 503);
  }
  const res = await fetch(
    `https://rtc.live.cloudflare.com/v1/turn/keys/${encodeURIComponent(env.TURN_KEY_ID)}/credentials/generate-ice-servers`,
    {
      method: "POST",
      headers: { Authorization: `Bearer ${env.TURN_KEY_API_TOKEN}`, "Content-Type": "application/json" },
      body: JSON.stringify({ ttl: TURN_TTL_S }),
    },
  );
  if (!res.ok) return json({ error: `TURN API returned ${res.status}` }, 502);
  const { iceServers } = (await res.json()) as { iceServers: unknown };
  return json({ iceServers, ttl: TURN_TTL_S });
}
