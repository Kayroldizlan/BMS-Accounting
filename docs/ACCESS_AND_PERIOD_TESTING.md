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

`tests/sql/document_corrections_assertions.sql` checks cancellation and reversal for every correctable document, role denial, locked periods, immutability, audit events, and function grants. `tests/sql/myinvois_profiles_assertions.sql` checks the MyInvois profile updates. `tests/sql/myinvois_processing_assertions.sql` checks the MyInvois queue, worker-only functions, and audit trail.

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

## Browser role tests

```bash
npm run test:e2e
```

Requires Docker, the Supabase CLI, and Google Chrome. Set `E2E_CHROME_PATH` or `E2E_BROWSER_CHANNEL` to use another Chromium browser.

`scripts/test-e2e.mjs` starts a disposable Supabase stack named `erp-e2e` on ports 55320 to 55322, applies every migration, builds the application against it, and serves it on `127.0.0.1:3100`. Variables from local `.env*` files are blanked, and the run stops if the Supabase URL is not local. The stack is removed afterwards. `E2E_KEEP=1` leaves it running for debugging.

`tests/e2e/roles.mjs` creates one disposable user for each of owner, admin, accountant, bookkeeper, auditor, and viewer and checks:

- Navigation matches the database grants and every visible route loads.
- Guarded routes show the denial message.
- Create, post, cancel, reverse, period, settings, and MyInvois controls appear only with the matching permission.
- Profit and loss, balance sheet, trial balance, and ledger show data.
- Forbidden operations are rejected through server actions, the application API, and direct database calls, and leave the data unchanged.
- Permitted roles create customers and post journals in the UI, lock and unlock a period, and see the locked-period message.
- MyInvois controls submit, refresh, cancel, reject, and retry, and stop before any network call because the disposable company holds only placeholder ciphertext.

Run `npm run build` again afterwards if a local production build is needed, because the e2e build embeds the disposable Supabase URL.
