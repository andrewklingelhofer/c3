import { toNextJsHandler } from "better-auth/next-js";
import { authFor } from "@/lib/auth";

// Select the same signed state cookie for the start and return of each flow.
// Better Auth still checks the cookie, database record, origin and expiry.
async function handle(request: Request) {
  const path = new URL(request.url).pathname.replace(/\/$/, "");
  if (request.method === "POST" && (path === "/api/auth/sign-in/social" || path === "/api/auth/link-social")) {
    const body = await request.clone().json().catch(() => null);
    return authFor(body?.provider).handler(request);
  }
  return authFor(path === "/api/auth/callback/apple" ? "apple" : "google").handler(request);
}

export const { GET, POST } = toNextJsHandler(handle);
