# Otoni web

Next.js, Better Auth and Postgres. Use Node.js 24 and pnpm 12.18.0.

```sh
pnpm install --frozen-lockfile
createdb tether_web
cp -n .env.example .env.local
```

Set `BETTER_AUTH_SECRET` to a fresh value from `openssl rand -base64 32` in `.env.local`. Keep the database local.

```sh
pnpm db:migrate
pnpm dev
```

Open [localhost:3000](http://localhost:3000). For sign-in, use your own [provider credentials](.env.example) and register `/api/auth/callback/google` or `/api/auth/callback/apple` on your origin. Apple needs HTTPS. Keep the signing key outside the repo and renew its client secret within 180 days.

## Waitlist

People join by signing in and answering a few questions. There are no referral links; the share card after joining points at the plain site URL. Invites go out in signup order:

```sh
pnpm invite 50           # dry run: the next 50 who finished signing up
pnpm invite 50 --apply   # mark them invited
pnpm stats               # signups and sources
```

Run `pnpm typecheck && pnpm lint && pnpm test && pnpm build` before shipping. Set `OTONI_GITHUB_PUBLIC=1` at build time to show the repository link in production.

## Search and AI

Homepage copy lives in `src/lib/content.ts`. The page, its structured data (`src/lib/seo.ts`) and `/llms.txt` all read from it, so edit copy there. `robots.txt` names the main AI crawlers explicitly. `pnpm test` checks that `/llms.txt` and the FAQ schema match the page.
