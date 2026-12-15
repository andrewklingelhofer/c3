import { NextResponse, type NextRequest } from "next/server";
import { getInviterFirstName } from "@/lib/waitlist";

/** GET /api/invite?r=<code> → { name } (inviter's first name only), for the "invited you" note. */
export async function GET(request: NextRequest) {
  const code = request.nextUrl.searchParams.get("r")?.toLowerCase() ?? "";
  try {
    const name = await getInviterFirstName(code);
    return NextResponse.json({ name }, { headers: { "Cache-Control": "public, max-age=300" } });
  } catch {
    // Database exceptions can contain SQL parameters and account details.
    console.error("invite lookup failed");
    return NextResponse.json({ name: null }, { headers: { "Cache-Control": "no-store" } });
  }
}
