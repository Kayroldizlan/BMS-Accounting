# Malaysia Accounting ERP

Standalone double-entry accounting for Malaysian businesses. This application is independent of BMS.

The application covers the general ledger, receivables, payables, inventory, cash operations, fixed assets, equity, and financial reports. MyInvois submission is implemented and stays disabled until credentials are configured.

## Stack

- Next.js App Router, TypeScript strict mode
- Tailwind CSS and shadcn/ui
- Supabase PostgreSQL, Auth, and Storage
- Zod validation
- Server-side business logic

## Local setup

```bash
cp .env.example .env.local
npm install
npm run dev
```

Fill `.env.local` with a Supabase project URL and publishable key before signing in. Keep `SUPABASE_SECRET_KEY`, `APP_ENCRYPTION_KEY`, and MyInvois client secrets off the browser. Do not prefix those names with `NEXT_PUBLIC_`.

The app runs without Supabase. Protected routes redirect to `/setup` until the public keys are present. No sample companies or financial records are created.

## Daily use

1. Sign in with a real user. Do not set `LOCAL_DEMO_AUTH` outside local development.
2. Select the company, confirm the chart of accounts, account mappings, and an open financial period.
3. Save documents as drafts first. Post only when the period is open. Correct a posted document from the correction panel on its page with a date and a reason.
4. Use the financial-year and month filters on reports. Drafts do not belong in the ledger.
5. Keep MyInvois live submission disabled until sandbox credentials, company identity, and a signing certificate are available.

Deployment and rollback are documented separately. This repository does not deploy the application. See `docs/CORRECTION_GAPS.md` for cancellation and reversal flows and their limits, and `docs/ACCESS_AND_PERIOD_TESTING.md` for role and period checks.

## Checks

```bash
npm test
npm run test:db
npm run typecheck
npm run lint
npm run build
```

`npm run test:db` applies the migrations to a disposable local PostgreSQL database and checks isolation, accounting, roles, and statements. Use `TEST_DB_DOCKER=1 npm run test:db` on a machine without a local `postgres` user. It does not touch a hosted Supabase project.

`npm run test:e2e` runs browser tests for every role against a disposable local Supabase stack. See `docs/ACCESS_AND_PERIOD_TESTING.md`.

## Migrations

Migration files live in `supabase/migrations`. Do not apply them to a production project without approval.

## Documents

- [PROJECT_SPEC.md](./PROJECT_SPEC.md)
- [DEVELOPMENT_LOG.md](./DEVELOPMENT_LOG.md)
- [docs/PHASE0_REPORT.md](./docs/PHASE0_REPORT.md)
- [docs/ARCHITECTURE.md](./docs/ARCHITECTURE.md)
- [docs/ERD.md](./docs/ERD.md)
- [docs/SECURITY.md](./docs/SECURITY.md)
- [docs/MIGRATIONS.md](./docs/MIGRATIONS.md)
- [docs/DEPLOYMENT.md](./docs/DEPLOYMENT.md)
- [docs/ROLLBACK.md](./docs/ROLLBACK.md)
- [docs/CORRECTION_GAPS.md](./docs/CORRECTION_GAPS.md)
- [docs/ACCESS_AND_PERIOD_TESTING.md](./docs/ACCESS_AND_PERIOD_TESTING.md)
- [docs/MYINVOIS_INTEGRATION.md](./docs/MYINVOIS_INTEGRATION.md)
- [docs/PHASE1_REPORT.md](./docs/PHASE1_REPORT.md)
