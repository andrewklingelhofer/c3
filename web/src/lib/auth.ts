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
    // Services ID (web), e.g. com.glacierlabs.tether.web
    clientId: process.env.APPLE_CLIENT_ID,
    // ES256 JWT, regenerate every <=6 months: `pnpm apple:secret`
    clientSecret: process.env.APPLE_CLIENT_SECRET,
    appBundleIdentifier: process.env.APPLE_APP_BUNDLE_IDENTIFIER,
  };
}

export const enabledProviders = Object.keys(socialProviders) as Array<"google" | "apple">;

export const auth = betterAuth({
  appName: "Otoni",
  baseURL: process.env.BETTER_AUTH_URL,
  secret: process.env.BETTER_AUTH_SECRET,
  database: drizzleAdapter(db, { provider: "pg", schema }),
  socialProviders,
  // Apple posts its callback from appleid.apple.com.
  trustedOrigins: ["https://appleid.apple.com"],
  account: {
    accountLinking: { enabled: true, trustedProviders: ["google", "apple"] },
  },
  session: {
    expiresIn: 60 * 60 * 24 * 60, // 60 days
    cookieCache: { enabled: true, maxAge: 5 * 60 },
  },
  advanced: {
    cookiePrefix: "tether",
    // Match the OAuth verification record lifetime, including time spent on 2FA.
    cookies: { state: { attributes: { maxAge: 10 * 60 } } },
  },
  plugins: [bearer(), nextCookies()], // must stay last
});

export type Session = typeof auth.$Infer.Session;
