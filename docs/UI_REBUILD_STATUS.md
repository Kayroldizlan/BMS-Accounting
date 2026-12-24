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

## Assumptions

- Cash sales debit cash or bank and credit revenue. They do not create a receivable.
- Stock receipts debit inventory and credit cash. Issues debit cost of sales and credit inventory.
- Daily close variance posts other income or operating expense against cash.
- Goods receipt notes still update purchase-order quantities only.
- Menu visibility follows role permissions already stored in the database.
- Financial year remains 1 April to 31 March.

## Not active

- Live MyInvois submission
- Paid subscription, WhatsApp credit, and affiliate flows
- Hosted migration and production deployment

## Migrations

- `202612230023_operations_schema.sql`
- `202612230024_operations_functions.sql`
- `202612230025_operations_security.sql`

These files are created only. They have not been applied to a hosted database.
