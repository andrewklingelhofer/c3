import { parse } from "tldts";

export const CAMPAIGN_COOKIE = "c3_campaign";
export const LEGACY_SOURCE_COOKIE = "tether_src";

export type Attribution = {
  source: string | null;
  medium: string | null;
  campaign: string | null;
  referrerDomain: string | null;
};

// Campaign labels only. Reject free-form text, credentials, email addresses and URLs.
function label(raw: unknown) {
  if (typeof raw !== "string") return null;
  const value = raw.trim().toLowerCase().replace(/ +/g, "-");
  return /^[a-z0-9][a-z0-9._-]{0,79}$/.test(value) ? value : null;
}

function domain(hostname: string) {
  const parsed = parse(hostname, { extractHostname: false });
  if (!parsed.isIcann || !parsed.domain || parsed.isIp) return null;
  if (parsed.domain === "vercel.app") return null;
  return parsed.domain;
}

export function firstTouch(url: URL, referer: string | null): Attribution | null {
  const query = url.searchParams;
  // Avoid attributing a new signup to an OAuth callback.
  if (query.has("auth") || (query.has("waitlist") && !query.has("utm_source") && !query.has("ref"))) return null;
  let referrerDomain = null;
  if (referer && URL.canParse(referer)) {
    const from = new URL(referer);
    if (["http:", "https:"].includes(from.protocol) && from.hostname !== url.hostname &&
        domain(from.hostname) !== domain(url.hostname) &&
        !["accounts.google.com", "appleid.apple.com", "account.apple.com"].includes(from.hostname)) {
      referrerDomain = domain(from.hostname);
    }
  }
  const source = label(query.get("utm_source")) ?? label(query.get("ref"));
  const medium = label(query.get("utm_medium"));
  const campaign = label(query.get("utm_campaign"));
  return source || medium || campaign || referrerDomain ? { source, medium, campaign, referrerDomain } : null;
}

export function readAttribution(cookie?: string, legacySource?: string): Attribution {
  let fields: Partial<Attribution> = {};
  if (cookie && cookie.length <= 800) {
    try { fields = JSON.parse(cookie) ?? {}; } catch { /* Treat malformed cookies as missing. */ }
  }
  const host = fields.referrerDomain;
  return {
    source: label(fields.source) ?? label(legacySource),
    medium: label(fields.medium),
    campaign: label(fields.campaign),
    referrerDomain: typeof host === "string" && /^[a-z0-9.-]{1,253}$/.test(host) ? domain(host) : null,
  };
}
