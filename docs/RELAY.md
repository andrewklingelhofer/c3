# Otoni Relay (Cloudflare Worker + Durable Object)

> Design history. The [current relay guide](../server/README.md) and [Worker source](../server/src/index.ts) describe the implemented protocol. Treat early cost estimates as historical.

Goal: the Mac is reachable from anywhere with a **stable URL**, **no extra install** (replaces the `cloudflared`
quick tunnel), **no accounts or database**, and **~$0** for personal use. The relay only forwards bytes that
are already end-to-end encrypted between the phone and the Mac.

## Connection ladder (automatic, phone races all of them)

| # | Path | Signaling | Media (screen) | Voice / Skydive commands |
|---|------|-----------|----------------|--------------------------|
| 1 | Same Wi-Fi | direct WebSocket :7420 | WebRTC P2P | data channel |
| 2 | Tailscale | direct WebSocket :7420 | WebRTC P2P | data channel |
| 3 | Relay | WebSocket via Worker | WebRTC P2P via STUN hole punching | data channel |
| 4 | Relay + TURN (**optional, off by default**) | WebSocket via Worker | WebRTC via Cloudflare TURN (1 TB/month free, then $0.05/GB) | data channel |
| 5 | Relay only | WebSocket via Worker | glance JPEGs over the relay | sealed signaling |

Voice is tiny (16 kHz PCM, about 256 kbps) and works on every path. Only the screen needs the heavier paths.

## Pieces

```
iPhone ──wss──▶  Worker  /v1/connect/:hostId ──▶ Durable Object "HostRoom" (one per Mac) ◀── wss /v1/host/:hostId ── Mac
                 Worker  /v1/turn  ──▶ Cloudflare Realtime TURN API (short-lived ICE credentials)
```

- **Worker** (stateless): routes requests, verifies auth, mints TURN credentials.
- **Durable Object `HostRoom`**: holds the Mac's persistent socket plus up to 4 phone sockets, and forwards frames.
  It uses the WebSocket Hibernation API, so an idle, connected Mac costs ~nothing.
- **Storage:** the DO stores just the host's public key (self-certifying, see below). No user table, no D1.

## Identity and auth (no accounts)

- Each Mac has an **Ed25519 signing key** (Keychain), alongside its existing X25519 key.
  `hostId = base32(sha256(signingPublicKey))[0..26]`, lowercase. The ID is derived from the key, so nobody can
  register someone else's hostId.
- **Mac → relay:** `GET /v1/host/:hostId?pk=<b64url pubkey>&ts=<unix ms>&sig=<b64url sig>`. The signature
  covers `"tether-relay-host|<hostId>|<ts>"`. The relay checks hash(pk) == hostId and that ts is within ±60 s,
  then verifies the signature.
- **Phone → relay:** `GET /v1/connect/:hostId?ticket=<ticket>`, where
  `ticket = b64url(JSON{hostId, deviceId, exp}) + "." + b64url(Ed25519 sig by the host key)`. The Mac issues
  tickets to paired phones over the encrypted channel (on pairing and on every connection) with a 30-day expiry.
  The relay verifies the ticket with the stored host key. The Mac can revoke a device by sending
  `{"t":"revoke","deviceId":…}`, which the DO stores in a deny list until the device's tickets expire.
- **Inside the relay pipe** the phone and Mac still run Otoni's own handshake (X25519 mutual auth +
  ChaCha20-Poly1305 sealed messages + DTLS-SRTP for media). The relay sees ciphertext, sizes and timing only.

## Framing

- Phone ↔ relay: exactly the same text frames as a direct connection (`WireMessage` JSON), so the phone code is
  unchanged. It's just another `wss://` URL in the route race.
- Relay ↔ Mac (multiplexed, text JSON):
  - relay → Mac: `{"t":"open","cid":"<id>"}`, `{"t":"msg","cid":"<id>","d":"<frame>"}`, `{"t":"close","cid":"<id>"}`
  - Mac → relay: `{"t":"msg","cid":"<id>","d":"<frame>"}`, `{"t":"close","cid":"<id>"}`, `{"t":"revoke","deviceId":"…"}`
  - Keepalive: Mac sends `{"t":"ping"}` every 30 s, and the relay answers via `setWebSocketAutoResponse` (no wake-up).
- Limits: 1 MiB per frame, 4 phones per host, unauthenticated sockets closed immediately, per-IP connect rate limit.

## TURN (optional; not used unless you set the secrets)

Otoni works without TURN: voice and commands always go through the relay, and when no direct WebRTC path exists
the screen falls back to glance mode. TURN only upgrades that last case to live video. T3 Code doesn't use TURN either
(its relay is a control plane only, and data goes over per-machine Cloudflare Tunnels).


`POST /v1/turn` with `Authorization: Ticket <ticket>` (phone) or a host signature. The Worker calls
`POST https://rtc.live.cloudflare.com/v1/turn/keys/$TURN_KEY_ID/credentials/generate-ice-servers` with
`Bearer $TURN_KEY_API_TOKEN` and `{"ttl": 3600}`, then returns `iceServers`. Secrets live in `wrangler secret`.

## Cost (personal use)

- Workers Free: 100k requests/day. WebSocket messages to a DO bill at 20:1, so an hour of voice (~90k frames)
  is ~4.5k requests.
- Durable Objects (SQLite-backed, available on Free): 13k GB-s/day free. An active session is ~0.13 GB × 3600 s
  ≈ 460 GB-s/hour, so ~28 h/day free. Hibernated idle connections are not billed for duration.
- TURN: first 1,000 GB/month free (shared with Realtime SFU), then $0.05/GB.
- Domain: `*.workers.dev` is free. A custom domain is optional.
- **Expected bill for one person: $0.** At scale, Workers Paid is $5/month base.

## Security checklist

- [x] E2E encryption independent of the relay (the relay is untrusted).
- [x] Self-certifying host IDs, so hostIds can't be hijacked.
- [x] Host-signed, expiring, revocable device tickets. The relay keeps no user database.
- [x] TURN credentials are short-lived and only issued to ticket holders. The API token never leaves the Worker.
- [x] Size, connection-count and rate limits in the DO. Idle phone sockets are closed after 10 min.
- [ ] Optional: Cloudflare WAF rate-limiting rule on `/v1/*` (1 free rule).
- [ ] Optional: certificate pinning is unnecessary because auth doesn't depend on TLS.

## Server (implementation notes)

The implementation is in `server/` (see `server/README.md`). Where this spec was silent, it fixes these details.
The few small additions are marked *(added)*.

- **Encodings.** `hostId` is lowercase RFC 4648 base32 (no padding) of `sha256(raw 32-byte Ed25519 public key)`,
  first 26 chars. `pk` and `sig` are base64url; padding is optional. `ts` is unix **milliseconds** as a decimal
  string, and the signed string uses it byte-for-byte.
- **Tickets.** `exp` is unix **milliseconds**. `deviceId` must match `[A-Za-z0-9_-]{1,64}`, which fits a UUID
  string. The signature covers the ASCII bytes of the base64url payload string, not the decoded JSON. The relay
  rejects tickets whose `exp` is more than 31 days ahead, so the deny list can expire.
- **Replay guard** *(added)*. Each host connection's `ts` must be strictly greater than the last accepted one.
  Without this, a leaked `/v1/host` URL could be replayed within ±60 s to kick the Mac off.
- **Revocation.** `{"t":"revoke","deviceId"}` closes that device's sockets (code 4003) and blocks the deviceId for
  31 days, the longest any ticket can live. If a revoked phone is paired again, give it a new deviceId.
- **`open` carries the device** *(added)*. The relay sends `{"t":"open","cid","deviceId"}`, so the Mac knows which
  paired phone the ticket claimed. That claim is still not proof: the Mac authenticates the phone in its own
  handshake.
- **`close`.** The Mac gets exactly one `{"t":"close","cid"}` for each phone that goes away for any reason other
  than the Mac's own `close`. A `msg` for an unknown cid is answered with `close`. When the host socket ends, its
  phones are closed with code 4001.
- **Reconnects.** A new host connection replaces the old one (code 4000) and closes the old session's phones.
- **Auth failures** are refused before the WebSocket upgrade, with an HTTP status and a JSON `{"error"}` body, so
  no unauthenticated socket is ever opened. The statuses are 401, 403 (revoked), 404 (unknown host), 429 (5th
  phone or rate limit) and 503 (host offline).
- **Frames.** Phones must send text. Binary frames close the phone with 1003, and frames over 1 MiB (UTF-8 bytes)
  close it with 1009. The same 1 MiB limit applies to `d` in the Mac's `msg`. Idle phones (no traffic either way
  for 10 min) are closed with 4008.
- **Ping.** The auto-response pair `{"t":"ping"}` → `{"t":"pong"}` applies to every socket in the Durable Object.
  A phone sending exactly `{"t":"ping"}` gets the relay's pong, and the Mac never sees that frame.
- **TURN host auth** uses the same `?pk=&ts=&sig=` query parameters as `/v1/host`. The response is
  `{"iceServers":[...],"ttl":3600}`. Without the secrets it returns 503 `TURN not configured`. The endpoint was
  checked against developers.cloudflare.com/realtime/turn in Dec 2026; Cloudflare recommends it over the older
  `credentials/generate` endpoint.
- **Rate limit.** The Workers Rate Limiting binding allows 60 `/v1/*` requests per minute per IP, approximately
  and per Cloudflare location.
