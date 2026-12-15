# Otoni relay

A Cloudflare Worker forwards encrypted traffic between paired devices. Each Mac has a Durable Object for its connections.

Use Node.js 24 and pnpm 12.18.0.

```sh
pnpm install --frozen-lockfile
pnpm test
pnpm dev
```

Tests start an isolated Worker without credentials. For local development, point the Mac relay setting at `http://127.0.0.1:8787`.

For self-hosting, choose your own Worker name in [wrangler.jsonc](wrangler.jsonc). Keep rate limits enabled and signed URLs out of logs. TURN is optional. Store its credentials in Wrangler secrets. The wire format and auth are described in [PROTOCOL.md](PROTOCOL.md).
