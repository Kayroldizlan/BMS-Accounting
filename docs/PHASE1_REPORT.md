# Phase 1 completion report

Phase 1 adds the accounting core to the existing standalone Finance ERP. Phase 0 files and migrations were kept. No accounting screens were added. No hosted migration or production deploy was run.

## Outcome

Local unit tests, database tests, typecheck, lint, and the production build passed. The GitHub check `phase0` failed on this branch and on `develop` because the runner's PostgreSQL user cannot read `tests/sql/supabase_stub.sql`. That CI failure is recorded below and is separate from the local test results.

## Files created

- `supabase/migrations/202612230004_phase1_accounting_schema.sql`
- `supabase/migrations/202612230005_phase1_accounting_guards.sql`
- `supabase/migrations/202612230006_phase1_accounting_functions.sql`
- `supabase/migrations/202612230007_phase1_accounting_security.sql`
- `src/lib/accounting/http.ts`
- `src/lib/accounting/schemas.ts`
- `src/lib/accounting/service.ts`
- `src/app/api/accounting/accounts/route.ts`
- `src/app/api/accounting/fiscal-years/route.ts`
- `src/app/api/accounting/general-ledger/route.ts`
- `src/app/api/accounting/journals/route.ts`
- `src/app/api/accounting/journals/[id]/route.ts`
- `src/app/api/accounting/journals/[id]/post/route.ts`
- `src/app/api/accounting/journals/[id]/reverse/route.ts`
- `src/app/api/accounting/journals/[id]/cancel/route.ts`
- `src/app/api/accounting/opening-balances/route.ts`
- `src/app/api/accounting/periods/[id]/lock/route.ts`
- `src/app/api/accounting/periods/[id]/unlock/route.ts`
- `src/app/api/accounting/periods/[id]/close/route.ts`
- `src/app/api/accounting/periods/[id]/reopen/route.ts`
- `src/app/api/accounting/trial-balance/route.ts`
- `tests/schemas.test.ts`
- `tests/sql/phase1_assertions.sql`
- `tests/sql/phase1_concurrency.sql`
- `docs/ACCOUNTING_ARCHITECTURE.md`
- `docs/ACCOUNTING_RULES.md`
- `docs/DATABASE_SCHEMA.md`
- `docs/PHASE1_REPORT.md`

## Files modified

- `PROJECT_SPEC.md`
- `DEVELOPMENT_LOG.md`
- `docs/MIGRATIONS.md`
- `scripts/test-migrations.sh`
- `src/lib/auth/permissions.ts`
- `tests/permissions.test.ts`

Phase 0 migrations were not modified.

## Database tables created

- `account_categories`
- `account_types`
- `chart_of_accounts`
- `fiscal_years`
- `fiscal_periods`
- `journal_entries`
- `journal_lines`
- `journal_reversals`
- `journal_attachments`

Phase 0 `accounting_periods` remains in the schema and is not used for posting.

## Database functions created

- `next_document_number`
- `require_permission`
- `create_fiscal_year`
- `lock_fiscal_period`
- `unlock_fiscal_period`
- `close_fiscal_period`
- `reopen_fiscal_period`
- `assert_journal_ready`
- `post_journal`
- `cancel_draft_journal`
- `reverse_journal`
- `post_opening_balances`
- `general_ledger`
- `trial_balance`

## API endpoints created

- `POST /api/accounting/accounts`
- `POST /api/accounting/fiscal-years`
- `POST /api/accounting/journals`
- `PATCH /api/accounting/journals/[id]`
- `POST /api/accounting/journals/[id]/post`
- `POST /api/accounting/journals/[id]/reverse`
- `POST /api/accounting/journals/[id]/cancel`
- `POST /api/accounting/opening-balances`
- `POST /api/accounting/periods/[id]/lock`
- `POST /api/accounting/periods/[id]/unlock`
- `POST /api/accounting/periods/[id]/close`
- `POST /api/accounting/periods/[id]/reopen`
- `GET /api/accounting/general-ledger`
- `GET /api/accounting/trial-balance`

## Security and RLS

Company rows stay isolated by row-level security. Draft journals can be written only with `journal.draft`. Posted journals have no client update or delete policy. Posting, reversal, opening balances, and period close re-check the signed-in user and permission inside the database function. A bookkeeper cannot post. One company cannot read another company's journals.

## Tests executed and results

| Check | Result |
| --- | --- |
| `npm test` | 17 tests passed |
| `npm run test:db` | Phase 0 and Phase 1 database tests passed, including concurrent posting |
| `npm run typecheck` | Passed |
| `npm run lint` | Passed |
| `npm run build` | Passed |
| GitHub `phase0` | Failed on this branch and on `develop` |

Database coverage included balanced posting, unbalanced rejection, duplicate posting, inactive accounts, cross-company accounts, locked and closed periods, draft editing, posted immutability, reversal, general ledger, trial balance, opening balances, period close, audit events, and concurrent posting.

## Known issues

- `pending_approval` is not a journal status because Phase 0 has no approval workflow.
- Opening-balance posting and reversal call `post_journal`, so the user also needs `journal.post`.
- Live API calls were not run against a hosted Supabase project.
- GitHub CI fails because `sudo -u postgres psql -f` cannot read the SQL files on the runner. The same failure is present on `develop`.

## Outstanding tasks

- Review pull request #2.
- Fix the CI file-permission failure before treating the GitHub check as green.
- Apply Phase 0 and Phase 1 migrations to a non-production Supabase project only after approval.
- Build source documents and accounting screens in later phases.

## Migration status

| Version | Status |
| --- | --- |
| `202612230001` to `202612230003` | Phase 0 migrations, unchanged |
| `202612230004` to `202612230007` | Created and applied only to a disposable local test database |

No migration was applied to production.
