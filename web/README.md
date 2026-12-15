# Otoni website (waitlist)

A one-page launch site: Next.js 16 on **Vercel**, Postgres on **Neon**, auth with **Better Auth** (Sign in with Apple and Google
only), Drizzle ORM. The relay in `../server` stays on Cloudflare and has nothing to do with this database.

```
src/app/page.tsx              the page (static shell, partially prerendered)
src/components/tether-scene   hero animation (iPhone → tether → Mac), fixed design canvas scaled to fit
src/components/connection-ladder  "always finds a way" route race
src/components/waitlist-*     signed-out CTA / signed-in position + referral card (streams per request)
src/app/api/waitlist/me/route.ts     returns the signed-in position and credits the referrer
src/proxy.ts                  remembers ?r=<code> and utm_source in cookies
src/lib/waitlist.ts           entry creation, position math, details
src/db/schema.ts              Better Auth tables + waitlist_entry
scripts/invite.mts            pnpm invite 50 [--apply]: next N people → invited, prints emails
scripts/apple-secret.mts      pnpm apple:secret: Sign in with Apple client secret (expires every 6 months)
```

## Traffic and signups

The `otoni.app` domain property in Google Search Console reports search clicks and impressions.
Keep the Google verification TXT record at Cloudflare. The production-only Cloudflare Web Analytics snippet
reports visits, page views, referrers and performance. Keep the website records DNS only.
The snippet uses a public site identifier and receives no account or profile fields from the app.

Run `pnpm stats --production` from this directory with the linked Vercel CLI to read aggregate signup,
referral and profile counts. It removes its temporary environment file and leaves local development settings
unchanged. `pnpm stats` reads the configured development database. Visits and accounts are separate counts.

## How the waitlist works

1. Visitor clicks **Continue with Apple/Google** (`authClient.signIn.social`, `callbackURL: "/?waitlist=1"`).
2. Better Auth creates `user` + `account` + `session`.
3. The reopened dialog posts to `/api/waitlist/me` so the referral cookie survives Apple’s cross-site form POST. It calls `ensureEntry()` and
   inserts one `waitlist_entry` per user with a random 6-char `referral_code`, and if the visitor came in via
   `?r=<code>`, increments the referrer's `referral_count`, all in one transaction. Self-referral is ignored.
4. **Position is computed, not stored:** order by `created_at - referral_count × 3 days` among `waiting` entries.
5. Invite in waves with `pnpm invite 50 --apply`, then add the printed emails to TestFlight.

## Local development

```sh
pnpm install
cp .env.example .env.local      # fill in BETTER_AUTH_SECRET (openssl rand -base64 32)
createdb tether_web             # or use a Neon dev branch URL
pnpm db:migrate
pnpm dev
```

Google sign-in works on `http://localhost:3000`. Apple requires an HTTPS return URL, so test it on a Vercel preview
or through a tunnel (`cloudflared tunnel --url http://localhost:3000`, then set `BETTER_AUTH_URL` to that URL and
add it to the Services ID).

Schema changes: edit `src/db/schema.ts`, then `pnpm db:generate && pnpm db:migrate`.

## Production setup

### 1. Vercel + Neon
- Vercel project with **Root Directory = `web`**.
- Neon via the Vercel Marketplace (Storage → Neon). It sets `DATABASE_URL` (pooled) and `DATABASE_URL_UNPOOLED`.
- Env vars: `BETTER_AUTH_SECRET`, `BETTER_AUTH_URL=https://<domain>`, `NEXT_PUBLIC_SITE_URL=https://<domain>`.
- Migrate: `vercel env pull .env.production.local && DATABASE_URL_UNPOOLED=... pnpm db:migrate`.

### 2. Google
Google Cloud Console → APIs & Services → Credentials → **Create OAuth client ID** (Web application).
- Authorized JavaScript origins: `https://<domain>`
- Authorized redirect URI: `https://<domain>/api/auth/callback/google`
- OAuth consent screen: app name Tether, scopes `email`, `profile`, `openid`, publish to production.
- Set `GOOGLE_CLIENT_ID`, `GOOGLE_CLIENT_SECRET`.

### 3. Apple
developer.apple.com → Certificates, Identifiers & Profiles:
1. **Identifiers → App IDs**: enable *Sign in with Apple* on `com.glacierlabs.tether.ios` (primary App ID).
2. **Identifiers → Services IDs → +**: e.g. `com.glacierlabs.tether.web`. Enable Sign in with Apple → Configure:
   primary App ID above, **Domains** `<domain>`, **Return URLs** `https://<domain>/api/auth/callback/apple`.
3. **Keys → +**: enable Sign in with Apple, download `AuthKey_<KEYID>.p8` (one-time download).
4. Generate the client secret locally: set `APPLE_CLIENT_ID`, `APPLE_KEY_ID`, `APPLE_PRIVATE_KEY_PATH` in `.env.local`,
   run `pnpm apple:secret`, put the output in Vercel as `APPLE_CLIENT_SECRET`. **It expires after 6 months**;
   put a reminder on the calendar.
5. If you'll email invites, register your sending domain under *Services → Sign in with Apple for Email
   Communication* so "Hide My Email" relay addresses accept your mail.

Providers without credentials are simply hidden from the server config; the button shows "isn't switched on yet".
