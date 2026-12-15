import { connection } from "next/server";

// Better Auth sends missing or expired state here. Don't forward any provider
// parameters to the page, its analytics, or a caller-supplied destination.
export async function GET() {
  // Static hosting drops the 303 when this response is prerendered.
  await connection();
  return new Response(null, {
    status: 303,
    headers: { Location: "/?waitlist=1&auth=failed", "Cache-Control": "private, no-store" },
  });
}
