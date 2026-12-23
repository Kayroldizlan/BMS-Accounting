# Phase 0 report

## 1. Architecture report

See [ARCHITECTURE.md](./ARCHITECTURE.md).

The product is a standalone Next.js application in `erp/`. It uses Supabase for PostgreSQL, Auth, and Storage. Server Components, Server Actions, and a server-only MyInvois client own business rules. The Frappe Books tree was left in place and was not used as the ERP foundation.

## 2. Folder structure

```text
erp/
  README.md
  PROJECT_SPEC.md
  DEVELOPMENT_LOG.md
  .env.example
  docs/
    PHASE0_REPORT.md
    ARCHITECTURE.md
    ERD.md
    SECURITY.md
    MIGRATIONS.md
  src/
    proxy.ts
    app/
      page.tsx
      setup/
      sign-in/
      sign-up/
      auth/callback/
      actions/
      app/
        onboarding/
        settings/company|branches|members|roles|security
    components/
      ui/
      layout/app-shell.tsx
    lib/
      env.ts
      auth/
      accounting/
      myinvois/
      crypto/
      supabase/
  supabase/migrations/
  tests/
  scripts/test-migrations.sh
```

## 3. Database ERD

See [ERD.md](./ERD.md).

## 4. Migration list

See [MIGRATIONS.md](./MIGRATIONS.md).

## 5. Security design

See [SECURITY.md](./SECURITY.md).

## 6. Testing results

Run on 2026-12-23 in this workspace:

| Check | Result |
| --- | --- |
| `npm test` | 15 tests passed |
| `npm run test:db` | Phase 0 migrations applied to a disposable local database; company isolation, viewer audit denial, audit immutability, and the valid-status guard passed |
| `npm run typecheck` | Passed |
| `npm run lint` | Passed |
| `npm run build` | Passed |

No hosted Supabase project was available, so sign-in against a live Auth server was not exercised. No production migration was run.

## 7. Next phase instructions

Do not start Phase 1 until this review is approved.

After approval, Phase 1 should:

1. Add the chart of accounts.
2. Generate accounting periods for 1 April to 31 March.
3. Add draft journals and a database function that posts only when debit equals credit, the period is open, and the company-scoped reference is unique.
4. Make posted journals immutable and correct them only by reversal and adjustment.
5. Keep all monetary columns as `NUMERIC`.
6. Add tests that posted journals cannot be updated and that reports read posted lines only.

MyInvois submission of real documents waits until source documents exist. Until LHDN returns `Valid`, the local status must stay unvalidated.
