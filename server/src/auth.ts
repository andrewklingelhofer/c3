// Identity and auth helpers for the Otoni relay (see server/PROTOCOL.md, "Identity and auth").
//
// There are no accounts: a Mac is identified by its Ed25519 public key. Its hostId is derived from
// that key, so the relay can check ownership of a hostId just by checking a signature.

/** Host signatures must have a timestamp within this window of the relay's clock. */
export const HOST_TS_SKEW_MS = 60_000;
/** Tickets are issued with a 30-day expiry; anything claiming to live longer is rejected. */
export const MAX_TICKET_LIFETIME_MS = 31 * 24 * 3600_000;

const HOST_ID_RE = /^[a-z2-7]{26}$/;
const DEVICE_ID_RE = /^[A-Za-z0-9_-]{1,64}$/;

export function isHostId(s: string): boolean {
  return HOST_ID_RE.test(s);
}

export function isDeviceId(s: unknown): s is string {
  return typeof s === "string" && DEVICE_ID_RE.test(s);
}

// ---------------------------------------------------------------------------------------------
// Encodings

/** Decodes base64url (padding optional). Returns null on malformed input. */
export function b64urlDecode(s: string): Uint8Array | null {
  if (!/^[A-Za-z0-9_-]*={0,2}$/.test(s)) return null;
  const b64 = s.replace(/=+$/, "").replace(/-/g, "+").replace(/_/g, "/");
  try {
    const bin = atob(b64 + "=".repeat((4 - (b64.length % 4)) % 4));
    return Uint8Array.from(bin, (c) => c.charCodeAt(0));
  } catch {
    return null;
  }
}

/** Lowercase RFC 4648 base32, no padding. */
export function base32Lower(bytes: Uint8Array): string {
  const alphabet = "abcdefghijklmnopqrstuvwxyz234567";
  let out = "";
  let bits = 0;
  let value = 0;
  for (const byte of bytes) {
    value = (value << 8) | byte;
    bits += 8;
    while (bits >= 5) {
      out += alphabet[(value >>> (bits - 5)) & 31];
      bits -= 5;
    }
  }
  if (bits > 0) out += alphabet[(value << (5 - bits)) & 31];
  return out;
}

const utf8 = new TextEncoder();

// ---------------------------------------------------------------------------------------------
// Host identity

/** hostId = first 26 chars of lowercase base32(sha256(raw 32-byte Ed25519 public key)). */
export async function hostIdFromPublicKey(pk: Uint8Array): Promise<string> {
  const digest = new Uint8Array(await crypto.subtle.digest("SHA-256", pk));
  return base32Lower(digest).slice(0, 26);
}

async function ed25519Verify(pk: Uint8Array, sig: Uint8Array, data: Uint8Array): Promise<boolean> {
  if (pk.length !== 32 || sig.length !== 64) return false;
  try {
    const key = await crypto.subtle.importKey("raw", pk, { name: "Ed25519" }, false, ["verify"]);
    return await crypto.subtle.verify({ name: "Ed25519" }, key, sig, data);
  } catch {
    return false;
  }
}

export type HostAuth = { ok: true; pk: Uint8Array; ts: number } | { ok: false; error: string };

/**
 * What a host signature is for. Each purpose signs a different string, so a signature made for one
 * endpoint can't be replayed against another (e.g. a TURN request's signature against /v1/host).
 */
export type HostSigPurpose = "host" | "turn";

/**
 * Verifies `?pk=<b64url>&ts=<unix ms>&sig=<b64url>` for `hostId`:
 * hash(pk) must equal hostId, ts must be within ±60 s, and sig must sign "otoni-relay-<purpose>|<hostId>|<ts>".
 */
export async function verifyHostSignature(
  hostId: string,
  params: URLSearchParams,
  purpose: HostSigPurpose = "host",
  now = Date.now(),
): Promise<HostAuth> {
  const pk = b64urlDecode(params.get("pk") ?? "");
  const sig = b64urlDecode(params.get("sig") ?? "");
  const tsStr = params.get("ts") ?? "";
  if (!pk || pk.length !== 32 || !sig || !/^\d{1,16}$/.test(tsStr)) return { ok: false, error: "missing or malformed pk/ts/sig" };
  const ts = Number(tsStr);
  if (Math.abs(ts - now) > HOST_TS_SKEW_MS) return { ok: false, error: "timestamp outside ±60 s" };
  if ((await hostIdFromPublicKey(pk)) !== hostId) return { ok: false, error: "public key does not match hostId" };
  // The signed string uses the ts exactly as sent, so the Mac's formatting is what counts.
  const signed = utf8.encode(`otoni-relay-${purpose}|${hostId}|${tsStr}`);
  if (!(await ed25519Verify(pk, sig, signed))) return { ok: false, error: "bad signature" };
  return { ok: true, pk, ts };
}

// ---------------------------------------------------------------------------------------------
// Device tickets: b64url(JSON{hostId, deviceId, exp}) + "." + b64url(sig over the b64url JSON string)

export interface TicketClaims {
  hostId: string;
  deviceId: string;
  /** Expiry, unix milliseconds. */
  exp: number;
}

export interface ParsedTicket {
  claims: TicketClaims;
  /** The exact ASCII bytes that were signed (the b64url payload string). */
  signed: Uint8Array;
  sig: Uint8Array;
}

/**
 * Parses a ticket and runs the checks that don't need the host key: shape, hostId match, expiry.
 * The Worker runs this before waking the Durable Object, so garbage is rejected cheaply.
 */
export function parseTicket(ticket: string, expectedHostId: string, now = Date.now()): ParsedTicket | { error: string } {
  const dot = ticket.indexOf(".");
  if (dot <= 0 || ticket.length > 2048) return { error: "malformed ticket" };
  const payloadB64 = ticket.slice(0, dot);
  const payload = b64urlDecode(payloadB64);
  const sig = b64urlDecode(ticket.slice(dot + 1));
  if (!payload || !sig || sig.length !== 64) return { error: "malformed ticket" };
  let claims: TicketClaims;
  try {
    claims = JSON.parse(new TextDecoder().decode(payload));
  } catch {
    return { error: "malformed ticket" };
  }
  if (typeof claims !== "object" || claims === null) return { error: "malformed ticket" };
  const { hostId, deviceId, exp } = claims;
  if (typeof hostId !== "string" || typeof deviceId !== "string" || typeof exp !== "number") return { error: "malformed ticket" };
  if (!DEVICE_ID_RE.test(deviceId)) return { error: "bad deviceId" };
  if (hostId !== expectedHostId) return { error: "ticket is for another host" };
  if (exp <= now) return { error: "ticket expired" };
  if (exp > now + MAX_TICKET_LIFETIME_MS) return { error: "ticket lifetime too long" };
  return { claims: { hostId, deviceId, exp }, signed: utf8.encode(payloadB64), sig };
}

/** Verifies a parsed ticket's signature with the host's stored public key. */
export function verifyTicketSignature(t: ParsedTicket, hostPk: Uint8Array): Promise<boolean> {
  return ed25519Verify(hostPk, t.sig, t.signed);
}

/** Read admission credentials only from the Authorization header. */
export function ticketFrom(request: Request): string | null {
  const auth = request.headers.get("Authorization");
  if (auth?.startsWith("Ticket ")) return auth.slice(7).trim();
  return null;
}
