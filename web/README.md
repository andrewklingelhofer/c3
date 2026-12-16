# C3 web

The website and account server: the landing page, the waitlist, and sign-in for the apps. Next.js, Better Auth and Postgres. Use Node.js 24, pnpm 12.18.0 and a local Postgres.

You don't need this to build or hack on the apps. The apps default to QR pairing without an account (see the [main README](../README.md#run-from-source)).

```sh
pnpm install --frozen-lockfile
createdb c3_web
cp -n .env.example .env.local
```

Set `BETTER_AUTH_SECRET` to a fresh value from `openssl rand -base64 32` in `.env.local`. Keep the database local.

```sh
pnpm db:migrate
pnpm dev
```

Open [localhost:3000](http://localhost:3000). The site runs without any sign-in provider. To test sign-in, add your own Google credentials and register `http://localhost:3000/api/auth/callback/google` as a redirect URI. Apple needs HTTPS (a deployed origin or a tunnel), the return URL `/api/auth/callback/apple`, and a client secret from `pnpm apple:secret` that you renew within 180 days. Keep the `.p8` key outside the repo.

## Environment

All variables are listed in [.env.example](.env.example).

| Variable | Needed for | Notes |
| --- | --- | --- |
| `DATABASE_URL` | always | Pooled Postgres URL. Locally `postgresql://localhost/c3_web` (add `?host=/tmp` for a Homebrew socket). |
| `DATABASE_URL_UNPOOLED` | production migrations | Direct URL. Migrations and scripts prefer it; falls back to `DATABASE_URL`. |
| `BETTER_AUTH_SECRET` | always | `openssl rand -base64 32`. Changing it invalidates existing sign-in cookies. |
| `BETTER_AUTH_URL` | always | Public origin, e.g. `http://localhost:3000`. OAuth callbacks are built from it. |
| `NEXT_PUBLIC_SITE_URL` | optional | Canonical URL for metadata, sitemap and `llms.txt`. Falls back to Vercel's URL, then localhost. |
| `GOOGLE_CLIENT_ID`, `GOOGLE_CLIENT_SECRET` | Google sign-in | A provider is enabled only when both values are set. |
| `APPLE_CLIENT_ID`, `APPLE_CLIENT_SECRET` | Apple sign-in | Services ID and the JWT from `pnpm apple:secret`. |
| `APPLE_APP_BUNDLE_IDENTIFIER` | Apple sign-in | The iOS bundle ID, so native Apple tokens are accepted. |
| `APPLE_TEAM_ID`, `APPLE_KEY_ID`, `APPLE_PRIVATE_KEY_PATH` | `pnpm apple:secret` only | Never needed at runtime. |
| `CF_ANALYTICS_TOKEN` | optional | Cloudflare Web Analytics token. Loaded only on Vercel production when set. |
| `ENV_FILE` | scripts only | Points `db:*:prod`, `invite`, `access-code` and `apple:secret` at another env file, e.g. `.env.prod`. |

## Waitlist

People join by signing in and answering a few questions. There are no referral links; the share card after joining points at the plain site URL. Invites go out in signup order:

```sh
pnpm invite 50           # dry run: the next 50 who finished signing up
pnpm invite 50 --apply   # mark them invited
pnpm stats               # signups and sources
```

Access codes let someone skip the line from inside the app. The code is written to a private file outside the repo and only its digest is stored:

```sh
pnpm access-code create "beta testers" ~/Desktop/code.txt 10 30   # 10 uses, 30 days
pnpm access-code list
pnpm access-code revoke <id>
```

`access-code` refuses a non-local database unless you pass `ENV_FILE` on purpose.

## App sign-in

The apps sign in through `/api/native/start` → provider → `/api/native/finish`, which hands a one-time code back to the custom scheme `c3remote-auth`. The app exchanges it at `/api/native/exchange` for a bearer token and checks `/api/native/account`. To enable your own server, set `OTONI_REQUIRE_ACCOUNT = YES` and `OTONI_ACCOUNT_HOST` to its hostname in Config/Local.xcconfig. Set `NEXT_PUBLIC_SITE_URL` to the full public site URL for canonical links. Update privacy disclosures for your deployment before collecting data.

## Shipping

Run `pnpm typecheck && pnpm lint && pnpm test && pnpm build` before shipping.

## Search and AI

Homepage copy lives in `src/lib/content.ts`. The page, its structured data (`src/lib/seo.ts`) and `/llms.txt` all read from it, so edit copy there. `robots.txt` names the main AI crawlers explicitly. `pnpm test` checks that `/llms.txt` and the FAQ schema match the page.
