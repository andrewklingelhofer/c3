# C3 relay (Otoni protocol)

A Cloudflare Worker forwards end-to-end encrypted traffic between a Mac and its paired phones when they can't reach each other directly. Each Mac gets one Durable Object for its connections. The relay never sees plaintext and has no accounts: a Mac is identified by its signing key. The wire format and auth are in [PROTOCOL.md](PROTOCOL.md).

Use Node.js 24 and pnpm 12.18.0.

```sh
pnpm install --frozen-lockfile
pnpm typecheck
pnpm test        # starts an isolated local Worker; no Cloudflare account needed
pnpm dev         # http://127.0.0.1:8787
```

To use your local relay, open the C3 Mac app and set the relay URL to `http://127.0.0.1:8787`. Clear the field to turn the relay off. Paired phones pick up the new address the next time they connect to the Mac.

## Deploy your own

1. Pick your own Worker `name` in [wrangler.jsonc](wrangler.jsonc). If your account already uses rate-limit namespace `7420`, pick another `namespace_id`.
2. `pnpm wrangler login`, then `pnpm run deploy`.
3. Set the Mac app's relay URL to your `https://<name>.<subdomain>.workers.dev`, or set `OTONI_RELAY_HOST = <name>.<subdomain>.workers.dev` in `Config/Local.xcconfig` to make it your build's default.

It runs on the Workers Free plan. Keep the rate limit enabled and keep invocation logs off, because connection URLs carry signed tickets.

### Secrets

None are required. `TURN_KEY_ID` and `TURN_KEY_API_TOKEN` (a [Cloudflare Realtime TURN](https://developers.cloudflare.com/realtime/turn/) key) enable `POST /v1/turn`. The current apps don't call it; they fall back to streaming over the relay socket instead. Set them with `pnpm wrangler secret put TURN_KEY_ID`, or in `.dev.vars` (gitignored) for `pnpm dev`.

The optional variable `ROOM_TTL_MS` changes how long a Mac's relay storage is kept after it was last connected (default 30 days). The tests set it to 3 seconds.

## What it costs

The relay is built to stay at or near zero:

- Junk requests are rejected in the Worker before they can wake a Durable Object.
- Idle Macs hibernate. The Mac's 30-second keepalive is answered by an auto-response, so it doesn't wake the object.
- Durable Object storage holds only the host key, replay timestamps, when the Mac was last seen and revoked device IDs (at most 64). It's all deleted once the Mac has been gone for 30 days.
- When there's no direct path, the screen streams through the relay at about 2.5 Mbps. Workers don't bill for bandwidth, but the object stays awake while frames flow. Phones that go quiet for 10 minutes are disconnected, and throughput is capped per phone and per Mac (see PROTOCOL.md) so nobody can use the relay as a free bulk tunnel.
- TURN, if enabled, is billed by Cloudflare per GB beyond the free allowance.
