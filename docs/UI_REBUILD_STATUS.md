# UI rebuild status

Date: 2026-12-24.

## Completed

- Grouped Malay application shell with English toggle, company context, and period filters
- Dashboard figures from live counts, AR/AP aging, and trial balance; empty and onboarding states when no data exists
- Master data and settings screens for company, branches, chart of accounts, fiscal years, and AR/AP mappings
- Sales, AR, purchases, and AP screens on the existing server functions
- Operations backend for cash sales, expenses, vouchers, transfers, daily close, bank matching, inventory, assets, and equity
- Reports computed from posted journal lines: profit and loss, trial balance, balance sheet, ledger, cash flow, cash and bank book
- Staff list, import preview/confirm, and inactive subscription, add-on, and e-filing pages
- Manual journal screens: draft with at least two lines, client balance check, post, cancel draft, and reversal of a posted manual journal
- Opening balance form that posts through `post_opening_balances`
- Fiscal period lock, unlock, close, and reopen actions on the financial-year screen

## Assumptions

- Cash sales debit cash or bank and credit revenue. They do not create a receivable.
- Stock receipts debit inventory and credit cash. Issues debit cost of sales and credit inventory.
- Daily close variance posts other income or operating expense against cash.
- Goods receipt notes still update purchase-order quantities only.
- Menu visibility follows role permissions already stored in the database.
- Financial year remains 1 April to 31 March.
- Manual journal reversal is offered only for posted journals whose source is `manual`. Source documents keep their own reversal functions.

## Waiting on the database

- Hosted project `biyzbxehjahrgitpchtx` has migrations `202612230001` through `202612230012` only. Journal, opening-balance, and period actions need those tables and functions, which start at migration `202612230004`. They have not been retested against that hosted project in this change.
- Migrations `202612230013` through `202612230025` are not applied there. Operations screens that call those functions cannot complete until the migrations are applied.
- This change did not run database tests. Journal posting, reversal, opening balances, and period close are wired to existing server functions only.

## Not active

- Live MyInvois submission
- Paid subscription, WhatsApp credit, and affiliate flows
- Hosted migration and production deployment

## Next

- Apply the pending migrations to the BMS-Accounting project only after the `digest` search-path failure is resolved and approved
- Add reversal and multi-line entry on sales and purchase documents
- Retest posting screens against the migrated BMS-Accounting database

## Migrations

- `202612230023_operations_schema.sql`
- `202612230024_operations_functions.sql`
- `202612230025_operations_security.sql`

These files are created only. They have not been applied to a hosted database.
