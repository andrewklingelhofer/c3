import "server-only";
import { bearer } from "better-auth/plugins";
import { betterAuth, type BetterAuthOptions } from "better-auth";
import { drizzleAdapter } from "better-auth/adapters/drizzle";
import { nextCookies } from "better-auth/next-js";
import { db, schema } from "@/db";

type SocialProviders = NonNullable<BetterAuthOptions["socialProviders"]>;

// Providers are enabled only when their credentials exist, so local dev works with just Google.
const socialProviders: SocialProviders = {};

if (process.env.GOOGLE_CLIENT_ID && process.env.GOOGLE_CLIENT_SECRET) {
  socialProviders.google = {
    clientId: process.env.GOOGLE_CLIENT_ID,
    clientSecret: process.env.GOOGLE_CLIENT_SECRET,
    prompt: "select_account",
  };
}

if (process.env.APPLE_CLIENT_ID && process.env.APPLE_CLIENT_SECRET) {
  socialProviders.apple = {
    // Services ID (web), e.g. com.example.otoni.web
    clientId: process.env.APPLE_CLIENT_ID,
    // ES256 JWT, regenerate every <=6 months: `pnpm apple:secret`
    clientSecret: process.env.APPLE_CLIENT_SECRET,
    appBundleIdentifier: process.env.APPLE_APP_BUNDLE_IDENTIFIER,
  };
}

export const enabledProviders = Object.keys(socialProviders) as Array<"google" | "apple">;

const options = {
  appName: "Otoni",
  baseURL: process.env.BETTER_AUTH_URL,
  secret: process.env.BETTER_AUTH_SECRET,
  database: drizzleAdapter(db, { provider: "pg", schema }),
  socialProviders,
  // Apple posts its callback from appleid.apple.com.
  trustedOrigins: ["https://appleid.apple.com"],
  account: {
    // Provider tokens are never used after sign-in; keep them unreadable if the database leaks.
    // Older plaintext rows still read and are re-encrypted at the next sign-in.
    encryptOAuthTokens: true,
    accountLinking: { enabled: true, trustedProviders: ["google", "apple"] },
  },
  session: {
    expiresIn: 60 * 60 * 24 * 60, // 60 days
    cookieCache: { enabled: true, maxAge: 5 * 60 },
  },
  advanced: {
    cookiePrefix: "otoni",
    // Match the OAuth verification record lifetime, including time spent on 2FA.
    cookies: { state: { attributes: { maxAge: 10 * 60 } } },
  },
  // Over HTTP only social sign-in, its callbacks and the error page are used. Everything else
  // stays closed: no reading provider tokens, listing sessions, or editing the user (which would
  // bypass the write-once questionnaire). Server code calls auth.api directly, unaffected by this.
  disabledPaths: [
    "/get-session", "/list-sessions", "/update-session",
    "/revoke-session", "/revoke-sessions", "/revoke-other-sessions",
    "/update-user", "/change-email", "/delete-user", "/delete-user/callback",
    "/list-accounts", "/account-info", "/get-access-token", "/refresh-token",
    "/link-social", "/unlink-account",
    "/sign-in/email", "/sign-up/email", "/change-password", "/verify-password",
    "/request-password-reset", "/reset-password", "/send-verification-email", "/verify-email",
  ],
  plugins: [bearer(), nextCookies()], // must stay last
} satisfies BetterAuthOptions;

// Google and Apple may both be open in the same browser. Keep their signed
// state cookies separate while sharing the same account and session cookies.
export const auth = betterAuth(options);
const appleAuth = betterAuth({
  ...options,
  advanced: {
    ...options.advanced,
    cookies: { state: { ...options.advanced.cookies.state, name: "otoni.apple.state" } },
  },
});
export const authFor = (provider: unknown) => provider === "apple" ? appleAuth : auth;

export type Session = typeof auth.$Infer.Session;
