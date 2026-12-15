import { NextResponse, type NextRequest } from "next/server";
import { CAMPAIGN_COOKIE, LEGACY_SOURCE_COOKIE, readAttribution } from "@/lib/attribution";
import { loadWaitlistView } from "@/lib/waitlist-view";

/**
 * The visitor's waitlist state, for the join modal. POST because the first call after sign-in
 * puts them on the list. It's a same-origin fetch, so the attribution cookie always comes along
 * (unlike Apple's cross-site callback).
 */
export async function POST(request: NextRequest) {
  try {
    const view = await loadWaitlistView(request.headers, {
      ...readAttribution(request.cookies.get(CAMPAIGN_COOKIE)?.value, request.cookies.get(LEGACY_SOURCE_COOKIE)?.value),
      country: request.headers.get("x-vercel-ip-country"),
    });
    const res = NextResponse.json(view, { headers: { "Cache-Control": "private, no-store" } });
    if (view.kind !== "signed-out") {
      res.cookies.delete("tether_ref"); // legacy referral cookie
      res.cookies.delete(LEGACY_SOURCE_COOKIE);
      res.cookies.delete(CAMPAIGN_COOKIE);
    }
    return res;
  } catch {
    // Database exceptions can contain SQL parameters and account details.
    console.error("waitlist view failed");
    return NextResponse.json({ error: "unavailable" }, { status: 503, headers: { "Cache-Control": "no-store" } });
  }
}
