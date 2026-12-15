import { NextResponse, type NextRequest } from "next/server";
import { CAMPAIGN_COOKIE, firstTouch, LEGACY_SOURCE_COOKIE } from "@/lib/attribution";

const REF_RE = /^[a-z2-9]{6}$/;
const THIRTY_DAYS = 60 * 60 * 24 * 30;

export function proxy(request: NextRequest) {
  if (request.method !== "GET" || request.headers.get("purpose") === "prefetch" || request.headers.has("next-router-prefetch")) {
    return NextResponse.next();
  }
  const url = request.nextUrl;
  const ref = url.searchParams.get("r")?.toLowerCase();
  const res = NextResponse.next();
  const opts = { httpOnly: true, sameSite: "lax", secure: true, path: "/", maxAge: THIRTY_DAYS } as const;
  if (ref && REF_RE.test(ref) && !request.cookies.has("tether_ref")) {
    res.cookies.set("tether_ref", ref, opts);
  }
  if (!request.cookies.has(CAMPAIGN_COOKIE) && !request.cookies.has(LEGACY_SOURCE_COOKIE)) {
    const touch = firstTouch(new URL(request.url), request.headers.get("referer"));
    if (touch) res.cookies.set(CAMPAIGN_COOKIE, JSON.stringify(touch), opts);
  }
  return res;
}

export const config = { matcher: ["/", "/support", "/privacy-policy", "/terms-and-conditions"] };
