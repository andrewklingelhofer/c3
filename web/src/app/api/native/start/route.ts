import { randomBytes } from "node:crypto";
import { NextResponse, type NextRequest } from "next/server";
import { authFor, enabledProviders } from "@/lib/auth";
import { digest, nativeCookie, nativeError, nativeHeaders, randomValue } from "@/lib/native-auth";
import { scrubbed } from "@/lib/scrubbed";

export const GET = scrubbed("native start GET", async (request: NextRequest) => {
  const params = request.nextUrl.searchParams;
  const provider = params.get("provider");
  const state = params.get("state") ?? "";
  const challenge = params.get("challenge") ?? "";
  if ((provider !== "apple" && provider !== "google") || !enabledProviders.includes(provider)
    || !randomValue.test(state) || !randomValue.test(challenge)) return nativeError();

  const nonce = randomBytes(32).toString("base64url");
  const callbackURL = `/api/native/finish?provider=${provider}&state=${state}&challenge=${challenge}&nonce=${nonce}`;
  // Better Auth owns provider state, nonce, cookies and the registered HTTPS callbacks.
  const signIn = await authFor(provider).api.signInSocial({
    body: { provider, callbackURL, errorCallbackURL: callbackURL + "&failed=1", disableRedirect: true },
    headers: request.headers,
    asResponse: true,
  });
  if (!signIn.ok) return nativeError(502);
  const { url } = await signIn.json();
  const response = NextResponse.redirect(url, { status: 302, headers: nativeHeaders });
  for (const cookie of signIn.headers.getSetCookie()) response.headers.append("Set-Cookie", cookie);
  response.cookies.set(nativeCookie(provider), digest(state + "." + challenge + "." + nonce), {
    secure: true, httpOnly: true, sameSite: "lax", path: "/", maxAge: 600,
  });
  return response;
}, () => nativeError(503));
