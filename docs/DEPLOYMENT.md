# Deployment

This application is not deployed by the current local work. Use this checklist only after a target host and approval are named.

## Current status

- No deployment host has been chosen and no production approval exists.
- The repository has no host configuration or deployment workflow. CI runs checks only.
- Migrations through `202612280029_myinvois_profiles` are applied to hosted project `biyzbxehjahrgitpchtx`. This code requires `202612280028` and `202612280029`.
- Local `.env.local` has the Supabase settings only. `APP_ENCRYPTION_KEY` and MyInvois credentials are absent.

## Inputs still required

1. A Node.js host that can run `npm run build` and `npm run start`, and the public domain for it.
2. Approval to deploy, and confirmation of which Supabase project that host should use.
3. The Supabase Auth site URL and redirect URLs for that domain.
4. The environment values listed below, entered in the host's secret store.

## Before any deploy

1. Confirm the target is the intended host and the intended Supabase project.
2. Confirm `LOCAL_DEMO_AUTH` is unset. Demo authentication is accepted only when `NODE_ENV=development` and `LOCAL_DEMO_AUTH=true`.
3. Confirm secrets stay in the host environment and are not committed. `.env*` is ignored except `.env.example`.
4. Run `npm test`, `npm run lint`, `npm run typecheck`, and `npm run build` on the commit that will be released.
5. Apply only reviewed migrations to the approved Supabase project. Do not run `db push`, reset, or repair against another project.

## Required environment

Public:

- `NEXT_PUBLIC_SUPABASE_URL`
- `NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY`

Server only:

- `SUPABASE_SECRET_KEY` or `SUPABASE_SERVICE_ROLE_KEY`
- `APP_ENCRYPTION_KEY`
- `CRON_SECRET` if a worker is enabled
- `MYINVOIS_ENVIRONMENT=sandbox` until production credentials and approval exist
- MyInvois client id and secret for the selected environment

Never prefix server secrets with `NEXT_PUBLIC_`.

Code review notes:

- The running application uses the public Supabase URL and publishable key with the signed-in user's session. `src/lib/supabase/admin.ts` and `src/lib/crypto/secrets.ts` are not called by any page or route yet, so `SUPABASE_SECRET_KEY`, `APP_ENCRYPTION_KEY`, and `CRON_SECRET` are only needed once those features are wired.
- `SUPABASE_DB_URL` is a local migration aid. Do not give it to the application host.
- `next.config.ts` calls `assertNoPublicSecrets`, so development and build stop when a known secret is prefixed with `NEXT_PUBLIC_` or a secret Supabase key is placed in `NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY`.
- `NEXT_PUBLIC_*` values are embedded at build time, so they must be present during `npm run build`.
- Set the Supabase Auth site URL and redirect URLs to the approved host before users sign in.

## Release steps

1. Build with `npm run build`.
2. Start with `npm run start` on the approved host.
3. Sign in with a real user. Do not enable local demo authentication.
4. Open the company, confirm the chart, mappings, and open periods.
5. Confirm MyInvois live submission remains disabled until sandbox credentials, company TIN, and a signing certificate are available.

## What this checklist does not do

- It does not change DNS.
- It does not upload a build.
- It does not apply migrations.
- It does not create MyInvois credentials.
