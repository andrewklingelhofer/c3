import { randomBytes } from "node:crypto";
import { NextResponse, type NextRequest } from "next/server";
import { db, schema } from "@/db";
import { auth } from "@/lib/auth";
import { digest, grantID, nativeCookie, nativeError, nativeHeaders, randomValue } from "@/lib/native-auth";
import { scrubbed } from "@/lib/scrubbed";

export const GET = scrubbed("native finish GET", async (request: NextRequest) => {
  const params = request.nextUrl.searchParams;
  const provider = params.get("provider");
  if (provider !== "google" && provider !== "apple") return nativeError();
  const state = params.get("state") ?? "";
  const challenge = params.get("challenge") ?? "";
  const nonce = params.get("nonce") ?? "";
  if (!randomValue.test(nonce) || !randomValue.test(state) || !randomValue.test(challenge)
    || request.cookies.get(nativeCookie(provider))?.value !== digest(state + "." + challenge + "." + nonce)) return nativeError();

  // Never accept a caller-supplied app URL or put a session token in a redirect.
  const url = new URL("c3remote-auth://callback");
  url.searchParams.set("state", state);
  const signedIn = params.has("failed") ? null : await auth.api.getSession({
    headers: request.headers, query: { disableCookieCache: true },
  });
  if (signedIn) {
    const code = randomBytes(32).toString("base64url");
    const id = grantID(code, challenge);
    await db.insert(schema.verification).values({
      id, identifier: id, value: signedIn.session.id, expiresAt: new Date(Date.now() + 60_000),
    });
    url.searchParams.set("code", code);
  } else {
    url.searchParams.set("error", "cancelled");
  }
  const response = new NextResponse(null, { status: 302, headers: { ...nativeHeaders, Location: url.href } });
  response.cookies.set(nativeCookie(provider), "", { secure: true, httpOnly: true, path: "/", maxAge: 0 });
  return response;
}, () => nativeError(503));
