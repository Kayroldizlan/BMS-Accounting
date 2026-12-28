# Access and period testing

Role and closed-period behaviour is tested in a disposable local database. The hosted owner account and hosted periods are left unchanged.

## Automated checks

```bash
npm test
TEST_DB_DOCKER=1 npm run test:db
```

`TEST_DB_DOCKER=1` starts a throwaway PostgreSQL 17 container with no network and removes it afterwards. Without that variable, `npm run test:db` uses the local `postgres` OS user, as CI does.

`tests/sql/operations_statements_assertions.sql` creates a separate test company with owner, bookkeeper, auditor, and viewer members and checks:

- Bookkeeper can draft journals and expenses, and cannot post journals or expenses, cancel invoices, create transfers, or close periods.
- Auditor can read journals, audit events, expenses, and statements, and cannot post or create operations records.
- Viewer can read statements and the general ledger, and cannot write.
- A user from another company cannot read statements.
- The owner membership is unchanged at the end.
- After a period is closed, manual journal, expense, and stock posting are rejected and leave no partial changes. Posting succeeds again after reopening.

`tests/sql/document_corrections_assertions.sql` checks cancellation and reversal for every correctable document, role denial, locked periods, immutability, audit events, and function grants. `tests/sql/myinvois_profiles_assertions.sql` checks the MyInvois profile updates.

`tests/corrections-and-roles.test.ts` checks navigation and invoice actions for the same roles. `tests/document-corrections.test.ts` checks correction rules, input validation, secret exposure, and demo authentication.

## Expected role behaviour

| Role | Can | Cannot |
| --- | --- | --- |
| owner, admin | Everything, including company settings and the company MyInvois profile. | Edit or delete posted records. |
| accountant | Post and reverse documents, including credit notes and operations records. | Manage company settings. |
| bookkeeper | Draft journals, invoices, credit notes, receipts, and expenses. Cancel draft credit notes and expenses. Post stock movements, cash sales, and daily close. | Post or reverse journals, reverse documents, post or cancel invoices, post expenses, manage assets, equity, transfers, or periods. |
| auditor | Read journals, audit history, customers, suppliers, inventory, and reports. | Create or post anything. |
| viewer | Read reports, statements, aging, inventory, fiscal periods, and the customer list used by statements. | Read journals or audit history. Create or post anything. |

`/app/settings/roles` shows the grants stored in the database.

Forms and posting buttons are hidden when the signed-in role lacks the permission. The database functions remain the enforcing check. `src/lib/auth/permissions.ts` mirrors the grants in the migrations.

## Resolved in migration 028

- `report.read` can read fiscal years and periods, so viewer report filters work.
- `ar.statement.read` and `ar.aging.read` can read customers for the statement picker.
- `einvoice.read` can read `ar_settings` for the MyInvois readiness check.
- `reverse_journal` rejects system journals in the database.
- Signed-out callers can no longer execute application functions.

## Remaining decisions for the owner

- Bookkeeper can post stock movements, cash sales, and daily close even though journal posting is withheld. Only owner, admin, and accountant can reverse those records.
- Auditor and viewer navigation hides the entry screens, although some of those records are readable through the database.

## Manual browser check with real users

This has not been run. It needs:

1. A non-production Supabase project or a local Supabase stack with all migrations applied.
2. Three separate test users, each with one active membership: bookkeeper, auditor, and viewer. Keep the owner account as it is.
3. A test company with a chart of accounts, mappings, and an open fiscal year.

Then sign in as each user and confirm the navigation, the absence of forbidden actions, and that reports load. Close a period only in that test environment.
