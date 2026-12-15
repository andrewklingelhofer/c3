// Tether relay Worker: stateless router in front of one HostRoom Durable Object per Mac.
//
//   GET  /v1/host/:hostId?pk=&ts=&sig=      Mac WebSocket (host signature)
//   GET  /v1/connect/:hostId?ticket=        phone WebSocket (host-signed device ticket)
//   GET  /v1/status/:hostId                 {online}, ticket auth (Authorization: Ticket <t> or ?ticket=)
//   POST /v1/turn                           {iceServers}, ticket auth or host signature (?pk=&ts=&sig=)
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
        const auth = await verifyHostSignature(hostId, url.searchParams);
        if (!auth.ok) return json({ error: auth.error }, 401);
        return room.fetch(internal("/host", request, hostId, { "X-Tether-Pk": url.searchParams.get("pk")!, "X-Tether-Ts": String(auth.ts) }));
      }
      case "connect": {
        if (request.headers.get("Upgrade")?.toLowerCase() !== "websocket") return json({ error: "expected WebSocket" }, 426);
        const ticket = ticketFrom(request, url) ?? "";
        const parsed = parseTicket(ticket, hostId);
        if ("error" in parsed) return json({ error: parsed.error }, 401);
        return room.fetch(internal("/connect", request, hostId, { "X-Tether-Ticket": ticket }));
      }
      case "status": {
        if (request.method !== "GET") return json({ error: "method not allowed" }, 405);
        const ticket = ticketFrom(request, url) ?? "";
        const parsed = parseTicket(ticket, hostId);
        if ("error" in parsed) return json({ error: parsed.error }, 401);
        return room.fetch(internal("/verify", request, hostId, { "X-Tether-Ticket": ticket }));
      }
    }
    return json({ error: "not found" }, 404);
  },
} satisfies ExportedHandler<Env>;

/** Builds the request forwarded to the Durable Object (keeps the WebSocket upgrade headers). */
function internal(path: string, request: Request, hostId: string, extra: Record<string, string>): Request {
  const headers = new Headers(request.headers);
  headers.set("X-Tether-HostId", hostId);
  for (const [k, v] of Object.entries(extra)) headers.set(k, v);
  return new Request(`https://room${path}`, { method: "GET", headers });
}

/** POST /v1/turn: short-lived Cloudflare Realtime TURN credentials for ticket holders or the Mac. */
async function turn(request: Request, url: URL, env: Env): Promise<Response> {
  // Authenticate: a phone ticket (verified by the host's DO, which knows the key) or a host signature.
  const ticket = ticketFrom(request, url);
  if (ticket) {
    const claims = b64urlDecode(ticket.split(".")[0] ?? "");
    let hostId = "";
    try {
      hostId = claims ? String(JSON.parse(new TextDecoder().decode(claims)).hostId) : "";
    } catch {}
    const parsed = isHostId(hostId) ? parseTicket(ticket, hostId) : { error: "malformed ticket" };
    if ("error" in parsed) return json({ error: parsed.error }, 401);
    const room = env.HOST_ROOM.get(env.HOST_ROOM.idFromName(hostId));
    const verdict = await room.fetch(internal("/verify", request, hostId, { "X-Tether-Ticket": ticket }));
    if (!verdict.ok) return verdict;
  } else {
    const pk = b64urlDecode(url.searchParams.get("pk") ?? "");
    if (!pk || pk.length !== 32) return json({ error: "missing ticket or host signature" }, 401);
    const auth = await verifyHostSignature(await hostIdFromPublicKey(pk), url.searchParams);
    if (!auth.ok) return json({ error: auth.error }, 401);
  }

  if (!env.TURN_KEY_ID || !env.TURN_KEY_API_TOKEN) {
    return json({ error: "TURN not configured: set TURN_KEY_ID and TURN_KEY_API_TOKEN with `wrangler secret put`" }, 503);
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
