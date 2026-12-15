# Otoni relay

A Cloudflare Worker plus one Durable Object per Mac (`HostRoom`). It gives the Mac a stable `wss://` URL that
phones can reach from anywhere. It only forwards frames that are already end-to-end encrypted. The design is in
[`../docs/RELAY.md`](../docs/RELAY.md); its "Server" section lists where this implementation adds detail.

```
src/index.ts   Worker: routing, rate limit, host-signature check, cheap ticket checks, /v1/turn
src/room.ts    HostRoom Durable Object: sockets (Hibernation API), forwarding, limits, revoke list
src/auth.ts    hostId derivation, Ed25519 verification, ticket parsing
test/e2e.test.mjs  end-to-end test against `wrangler dev --local`
```

## Local development

```sh
cd server
pnpm install
pnpm dev                 # wrangler dev --local on http://127.0.0.1:8787
pnpm typecheck           # tsc --noEmit
pnpm test                # starts its own wrangler dev on a random port, about 45 s
```

For TURN in local dev, put the secrets in `server/.dev.vars`, which is gitignored:

```
TURN_KEY_ID=...
TURN_KEY_API_TOKEN=...
```

Without them, `POST /v1/turn` returns `503 {"error":"TURN not configured: ..."}`, and everything else still works.

In local dev only, when the relay closes a socket, the TCP teardown can lag about 10 s behind the close frame.
That is why some tests take 10 s. Clients should treat a received close frame as "closed".

## Deploy

1. Create a TURN key: Cloudflare dashboard → Realtime → TURN Server → Create. Note the **Turn Token ID** and the
   **API Token**.
2. Set the secrets. Each command prompts for its value.
   ```sh
   cd server
   pnpm wrangler secret put TURN_KEY_ID
   pnpm wrangler secret put TURN_KEY_API_TOKEN
   ```
3. Deploy:
   ```sh
   pnpm run deploy          # = wrangler deploy
   ```

The Worker is served at **`https://tether-relay.<your-account-subdomain>.workers.dev`**. The phone and Mac use
`wss://tether-relay.<sub>.workers.dev/v1/...`. The account subdomain is shown in the dashboard under Workers &
Pages, and `wrangler deploy` prints the full URL.

The first deploy applies the `v1` migration, which creates `HostRoom` as a SQLite-backed Durable Object. That type
is available on the Free plan.

The per-IP limit uses the Workers Rate Limiting binding (`ratelimits` in `wrangler.jsonc`, 60 requests per minute
per IP on `/v1/*`). I couldn't confirm that the binding is available on the Free plan. If `wrangler deploy` rejects
it, delete the `ratelimits` block. The code treats the binding as optional. You can use the free WAF rate-limiting
rule instead.

## API summary

| Route | Auth | Result |
|---|---|---|
| `GET /v1/host/:hostId?pk=&ts=&sig=` (WebSocket) | host signature | multiplexed host socket |
| `GET /v1/connect/:hostId?ticket=` (WebSocket) | device ticket | raw phone socket |
| `GET /v1/status/:hostId` | `Authorization: Ticket <t>` or `?ticket=` | `{"online":bool}` |
| `POST /v1/turn` | `Authorization: Ticket <t>`, or host `?pk=&ts=&sig=` | `{"iceServers":[...],"ttl":3600}` |

Refused connections get a plain HTTP error with a JSON body `{"error": "..."}` before any WebSocket opens:

- 401: bad or missing auth, stale or replayed timestamp, ticket expired or for another host
- 403: device revoked
- 404: unknown host, meaning the Mac has never connected
- 426: not a WebSocket upgrade
- 429: 5th phone, or rate limited
- 503: host offline

## Cost (from RELAY.md)

- Workers Free plan: 100k requests per day. WebSocket messages to a Durable Object are billed at 20:1, so an hour of
  voice (about 90k frames) is about 4.5k requests.
- Durable Objects (SQLite-backed, available on Free): 13k GB-s per day free. An active session is about
  0.13 GB × 3600 s ≈ 460 GB-s per hour, so about 28 h per day is free. Hibernated idle connections aren't billed
  for duration. The Mac's 30 s `{"t":"ping"}` is answered by `setWebSocketAutoResponse` and doesn't wake the
  object.
- TURN: the first 1,000 GB per month is free (shared with Realtime SFU), then $0.05/GB.
- Domain: `*.workers.dev` is free, and a custom domain is optional.
- **Expected bill for one person: $0.** At scale, Workers Paid has a $5/month base.
