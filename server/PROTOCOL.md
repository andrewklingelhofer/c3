# Otoni relay protocol

How the relay in this folder works. For setup, see the [relay guide](README.md).

The relay makes the Mac reachable from anywhere with a **stable URL**, **no extra install** and **no user
database**. The relay only forwards bytes that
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
- **Storage:** the DO stores just the host's public key (self-certifying, see below), replay-guard timestamps, when
  the Mac was last seen, and the revoked-device list. No user table, no D1. It is all deleted 30 days after the Mac
  was last connected.

## Identity and auth (no accounts)

- Each Mac has an **Ed25519 signing key** (Keychain), alongside its existing X25519 key.
  `hostId = base32(sha256(signingPublicKey))[0..26]`, lowercase. The ID is derived from the key, so nobody can
  register someone else's hostId.
- **Mac → relay:** `GET /v1/host/:hostId?pk=<b64url pubkey>&ts=<unix ms>&sig=<b64url sig>`. The signature
  covers `"otoni-relay-host|<hostId>|<ts>"`. The relay checks hash(pk) == hostId and that ts is within ±60 s,
  then verifies the signature.
- **Phone → relay:** `GET /v1/connect/:hostId` with `Authorization: Ticket <ticket>`, where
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
- Limits: 1 MiB per frame, 4 phones per host, throughput caps per phone and per host, unauthenticated sockets closed
  immediately, per-IP connect rate limit.

## TURN (optional; not used unless you set the secrets)

Otoni works without TURN: voice and commands always go through the relay, and when no direct WebRTC path exists
the screen falls back to glance mode. TURN only upgrades that last case to live video.

`POST /v1/turn` with `Authorization: Ticket <ticket>` (phone) or a TURN host signature (see below). The Worker calls
`POST https://rtc.live.cloudflare.com/v1/turn/keys/$TURN_KEY_ID/credentials/generate-ice-servers` with
`Bearer $TURN_KEY_API_TOKEN` and `{"ttl": 3600}`, then returns `iceServers`. Secrets live in `wrangler secret`.

## Security properties

- E2E encryption independent of the relay (the relay is untrusted).
- Self-certifying host IDs, so hostIds can't be hijacked.
- Host-signed, expiring, revocable device tickets. The relay keeps no user database.
- TURN credentials are short-lived and only issued to ticket holders. The API token never leaves the Worker.
- Size, connection-count, throughput and rate limits in the DO. Idle phone sockets are closed after 10 min.
- Each signed host string names its endpoint (`otoni-relay-host|…`, `otoni-relay-turn|…`), so a signature for one
  can't be replayed against the other.
- Certificate pinning is unnecessary because auth doesn't depend on TLS.

## Implementation details

Details the Worker fixes beyond the design above. Small additions are marked *(added)*.

- **Encodings.** `hostId` is lowercase RFC 4648 base32 (no padding) of `sha256(raw 32-byte Ed25519 public key)`,
  first 26 chars. `pk` and `sig` are base64url; padding is optional. `ts` is unix **milliseconds** as a decimal
  string, and the signed string uses it byte-for-byte.
- **Tickets.** `exp` is unix **milliseconds**. `deviceId` must match `[A-Za-z0-9_-]{1,64}`, which fits a UUID
  string. The signature covers the ASCII bytes of the base64url payload string, not the decoded JSON. The relay
  rejects tickets whose `exp` is more than 31 days ahead, so the deny list can expire.
- **Replay guard** *(added)*. Each host connection's `ts` must be strictly greater than the last accepted one.
  Without this, a leaked `/v1/host` URL could be replayed within ±60 s to kick the Mac off.
- **Revocation.** `{"t":"revoke","deviceId"}` closes that device's sockets (code 4003) and blocks the deviceId for
  31 days, the longest any ticket can live. If a revoked phone is paired again, give it a new deviceId. A deviceId
  that doesn't match the ticket format is ignored. Each Mac keeps at most 64 live revocations; past that the one
  closest to expiring is dropped.
- **Revocation and clock skew.** The 31-day block covers every ticket the Mac issued before revoking, as long as the
  Mac's clock was no more than a day fast when it issued them (30-day tickets). A ticket whose `exp` is further out
  is refused as too long-lived until it's within 31 days of expiry, and then it is accepted, possibly after the block
  has lapsed. That needs a Mac clock more than a day fast (which also stops it connecting to the relay, ±60 s), and
  the Mac's own handshake still refuses a device it has unpaired.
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
- **Throughput caps** *(added)*. Token buckets, in memory in the DO:
  - per phone, counting its frames plus the Mac's `d` frames to it: 4 MiB/s and 500 frames/s sustained, with
    bursts of 32 MiB and 5000 frames. Over that, the phone is closed with 4029 `phone rate limit exceeded`.
  - per Mac, counting every frame from the Mac and from all its phones: twice the per-phone figures. Over that, the
    phone the frame belongs to is closed with 4029 `relay rate limit exceeded`. A Mac frame for no live phone
    (junk, `revoke`, stale `cid`) closes the Mac with 4029, and its phones with 4001.

  The heaviest real traffic is the relayed screen: H.264 at ~2.5 Mbps and 30 fps, base64'd twice (inside the sealed
  `SessionMessage` and again in `WireMessage`), so ~4.5 Mbps on the wire, plus ~0.45 Mbps of voice the other way and
  ~100–200 frames/s in total. JPEG glance mode can reach ~2 MiB/s on a busy screen. The phone cap is ~7x the
  relayed video and 2x the worst glance case; it stops the relay from being a free bulk tunnel for identities minted
  just for that. The Mac's ping is an auto-response and doesn't count.
- **Cleanup** *(added)*. After the Mac disconnects, the DO deletes all its storage (`deleteAll`) once the Mac has been
  gone for 30 days and no revocation is still in force (revocations last 31 days, so a Mac's last revocation can
  hold the storage a day longer). An alarm does it. A connected Mac is never cleaned up: the alarm checks for open
  sockets first, and while the Mac is connected it records once a day that it was seen. A Mac that comes back after
  cleanup re-registers its key on connect; until then its phones get 401 like for an unknown host.
- **Ping.** The auto-response pair `{"t":"ping"}` → `{"t":"pong"}` applies to every socket in the Durable Object.
  A phone sending exactly `{"t":"ping"}` gets the relay's pong, and the Mac never sees that frame.
- **TURN host auth** uses `?pk=&ts=&sig=` like `/v1/host`, but the signature covers
  `"otoni-relay-turn|<hostId>|<ts>"`, so it can't open a host socket (and a host URL can't get TURN credentials).
  The Mac must be connected to the relay right now, and `ts` must be newer than both its current host connection's
  `ts` and its last TURN request's (replay guard). The current apps don't call `/v1/turn`. The response is
  `{"iceServers":[...],"ttl":3600}`. Without the secrets it returns 503 `TURN not configured`. The endpoint was
  checked against developers.cloudflare.com/realtime/turn in Dec 2026; Cloudflare recommends it over the older
  `credentials/generate` endpoint.
- **Rate limit.** The Workers Rate Limiting binding allows 60 `/v1/*` requests per minute per IP, approximately
  and per Cloudflare location.
