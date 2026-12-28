# Deployment

This application is not deployed by the current local work. Use this checklist only after a target host and approval are named.

## Current status

- No deployment host has been chosen and no production approval exists.
- The repository has no host configuration or deployment workflow. GitHub has no deployments, environments, or Actions secrets. CI runs checks only.
- Migrations through `202612280029_myinvois_profiles` are applied to hosted project `biyzbxehjahrgitpchtx`. This code requires `202612280028` and `202612280029`.
- `202612280030_myinvois_processing` is tested locally and not applied to the hosted project. Without it the application runs and the MyInvois actions stay unavailable.
- Local `.env.local` has the Supabase settings only. `APP_ENCRYPTION_KEY` and MyInvois credentials are absent.

## Inputs still required

1. A Node.js host (Node.js 20.9 or later; CI uses 22) that can run `npm run build` and `npm run start`, and the public HTTPS domain for it.
2. Approval to deploy, and confirmation of which Supabase project that host should use.
3. The Supabase Auth site URL and redirect URLs for that domain, including `<domain>/auth/callback`.
4. The environment values listed below, entered in the host's secret store.
5. For MyInvois: the inputs in `docs/MYINVOIS_INTEGRATION.md` and a scheduler that can call `/api/cron/myinvois` every minute.

## Before any deploy

1. Confirm the target is the intended host and the intended Supabase project.
2. Run `npm run check:deploy-env` with the host's environment. It reports missing or unsafe settings without printing values.
3. Confirm `LOCAL_DEMO_AUTH` is unset. Demo authentication is accepted only when `NODE_ENV=development` and `LOCAL_DEMO_AUTH=true`.
4. Confirm secrets stay in the host environment and are not committed. `.env*` is ignored except `.env.example`.
5. Run `npm test`, `npm run lint`, `npm run typecheck`, and `npm run build` on the commit that will be released.
6. Apply only reviewed migrations to the approved Supabase project. Do not run `db push`, reset, or repair against another project.

## Required environment

Public:

- `NEXT_PUBLIC_SUPABASE_URL`
- `NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY`

Server only, needed for MyInvois:

- `SUPABASE_SECRET_KEY` or `SUPABASE_SERVICE_ROLE_KEY`
- `APP_ENCRYPTION_KEY`, 32 random bytes in base64. Keep a backup; losing it makes stored credentials unreadable.
- `CRON_SECRET`, at least 16 characters
- `MYINVOIS_ENVIRONMENT=sandbox`
- `MYINVOIS_LIVE_SUBMIT=false` until sandbox credentials and approval exist
- `MYINVOIS_ALLOW_PRODUCTION=false`

MyInvois client credentials and the signing certificate are entered per company in the application and stored encrypted.

Never prefix server secrets with `NEXT_PUBLIC_`.

Code review notes:

- Pages and API routes use the signed-in user's session. Only the MyInvois worker and credential storage use the Supabase server key.
- `SUPABASE_DB_URL` is a local migration aid. Do not give it to the application host.
- `next.config.ts` calls `assertNoPublicSecrets`, so development and build stop when a known secret is prefixed with `NEXT_PUBLIC_` or a secret Supabase key is placed in `NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY`.
- `NEXT_PUBLIC_*` values are embedded at build time, so they must be present during `npm run build`.
- `next.config.ts` sets `X-Content-Type-Options`, `X-Frame-Options`, `Referrer-Policy`, and `Permissions-Policy`. HTTPS and HSTS are left to the host.
- If a reverse proxy rewrites the host header, forward the original host in `x-forwarded-host` so server actions are accepted.
- `GET /api/health` returns `200` when the Supabase settings are present and `503` otherwise.
- MyInvois routes declare `maxDuration` of 60 to 120 seconds. A host with shorter request limits should rely on the scheduled worker.
- Set the Supabase Auth site URL and redirect URLs to the approved host before users sign in.

## Scheduled MyInvois worker

```bash
curl -fsS -X POST -H "Authorization: Bearer $CRON_SECRET" "https://<approved-domain>/api/cron/myinvois"
```

Run it every minute once live submission is enabled. While `MYINVOIS_LIVE_SUBMIT` is off it returns without contacting LHDN.

## Release steps

1. Build with `npm run build`.
2. Start with `npm run start` on the approved host.
3. Check `/api/health`.
4. Sign in with a real user. Do not enable local demo authentication.
5. Open the company, confirm the chart, mappings, and open periods.
6. Confirm `/app/settings/myinvois` shows live submission as disabled until sandbox credentials, company TIN, and a signing certificate are available.

## What this checklist does not do

- It does not change DNS.
- It does not upload a build.
- It does not apply migrations.
- It does not create MyInvois credentials.
