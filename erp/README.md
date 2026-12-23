# Malaysia Accounting ERP

Standalone double-entry accounting for Malaysian businesses. This application is independent of BMS and of the Frappe Books tree that currently sits beside it in this repository.

Phase 0 is the review gate. It establishes architecture, tenancy, authentication, permissions, the financial calendar, and the LHDN MyInvois boundary. Journal posting and other accounting modules stay closed until Phase 0 is approved.

## Stack

- Next.js App Router, TypeScript strict mode
- Tailwind CSS and shadcn/ui
- Supabase PostgreSQL, Auth, and Storage
- Zod validation
- Server-side business logic

## Local setup

```bash
cd erp
cp .env.example .env.local
npm install
npm run dev
```

Fill `.env.local` with a Supabase project URL and publishable key before signing in. Keep `SUPABASE_SECRET_KEY`, `APP_ENCRYPTION_KEY`, and MyInvois client secrets off the browser. Do not prefix those names with `NEXT_PUBLIC_`.

The app runs without Supabase. Protected routes redirect to `/setup` until the public keys are present. No sample companies or financial records are created.

## Checks

```bash
npm test
npm run test:db
npm run typecheck
npm run lint
npm run build
```

`npm run test:db` applies the Phase 0 migrations to a disposable local PostgreSQL database and checks company isolation, audit immutability, and the rule that an e-Invoice cannot be marked valid before LHDN confirmation. It does not touch a hosted Supabase project.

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
