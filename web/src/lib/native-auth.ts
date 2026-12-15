import "server-only";
import { createHash } from "node:crypto";

export const nativeHeaders = {
  "Cache-Control": "private, no-store",
  "Referrer-Policy": "no-referrer",
  "X-Robots-Tag": "noindex",
};
export const nativeCookie = (provider: "apple" | "google") => `__Host-otoni-native-${provider}`;
export const randomValue = /^[A-Za-z0-9_-]{43}$/;
export const digest = (text: string) => createHash("sha256").update(text).digest("base64url");
export const grantID = (code: string, challenge: string) => "native:" + digest(code + "." + challenge);

export function nativeError(status = 400) {
  return Response.json({ error: "Sign-in could not be completed." }, { status, headers: nativeHeaders });
}
