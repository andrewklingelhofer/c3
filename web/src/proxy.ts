import { NextResponse, type NextRequest } from "next/server";

const REF_RE = /^[a-z2-9]{6}$/;
const THIRTY_DAYS = 60 * 60 * 24 * 30;

/** Remembers ?r=<code> and utm_source for when the visitor eventually signs in. */
export function proxy(request: NextRequest) {
  const url = request.nextUrl;
  const ref = url.searchParams.get("r")?.toLowerCase();
  const src = url.searchParams.get("utm_source") ?? url.searchParams.get("ref");
  if (!ref && !src) return NextResponse.next();

  const res = NextResponse.next();
  const opts = { httpOnly: true, sameSite: "lax", secure: true, path: "/", maxAge: THIRTY_DAYS } as const;
  if (ref && REF_RE.test(ref) && !request.cookies.has("tether_ref")) {
    res.cookies.set("tether_ref", ref, opts);
  }
  if (src && !request.cookies.has("tether_src")) {
    res.cookies.set("tether_src", src.slice(0, 100), opts);
  }
  return res;
}

export const config = { matcher: "/" };
