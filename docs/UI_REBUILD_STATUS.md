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
- Multi-line entry for quotations, sales orders, sales invoices, credit notes, debit notes, purchase requisitions, purchase orders, supplier bills, supplier adjustments, and goods receipts
- Correction panels for credit notes, stock movements, assets, depreciation, equity, cash sales, transfers, expenses, vouchers, and daily closing
- Document correction UI on existing functions: cancel a draft or approved sales invoice, reverse a posted fulfilment, reverse a posted supplier bill, payment, goods receipt, and supplier adjustment
- Sales order fulfilment from the order detail screen, using `fulfil_sales_order_result`. Fulfilment updates quantities only and does not post a journal.
- Accepted quotations can be converted to a sales order through `convertQuotation`
- Purchase orders that have not been received or invoiced can be cancelled with a reason through `cancel_purchase_order`
- Approved or partially converted requisitions can be converted to a purchase order. The screen shows requested, converted, and remaining quantities. Conversion creates a purchase order and does not post a journal.
- A posted standalone supplier credit note can be allocated to an open bill of the same supplier and currency. The screen shows credit and bill balances. Allocation updates subledger balances only and does not create a new journal.

## Assumptions

- Cash sales debit cash or bank and credit revenue. They do not create a receivable.
- Stock receipts debit inventory and credit cash. Issues debit cost of sales and credit inventory.
- Daily close variance posts other income or operating expense against cash.
- Goods receipt notes still update purchase-order quantities only.
- Menu visibility follows role permissions already stored in the database.
- Financial year remains 1 April to 31 March.
- Manual journal reversal is offered only for posted journals whose source is `manual`.
- A posted sales invoice cannot be cancelled. The existing rule requires a credit note. Customer receipts have no reverse function in the current service, so the receipt screen does not offer reversal.

## Waiting on the database

- Hosted project `biyzbxehjahrgitpchtx` has migrations `202612230001` through `202612230012` only. Later document, reversal, and operations actions need migrations that are not applied there.
- The hosted migration ledger stores those applied names with timestamp versions, not the filename prefixes `202612230001` through `202612230012`. The CLI matches history by version, so a push can treat the local files as unapplied until the ledger is reconciled.
- Migrations `202612230013` through `202612230025` are not applied on that project. Screens that call those functions cannot complete until the migrations are applied.
- Functions that call `digest` in migrations `202612230013`, `202612230014`, `202612230016`, and `202612230019` now set `search_path` to `public, extensions, pg_temp`. That code change has not been applied to the hosted project.
- This change did not run database tests, typecheck, lint, or build. Multi-line create, cancel, and reversal are wired to existing server functions only.
- Local `/app` routes still redirect to `/setup` while Supabase public keys are absent.

## Not active

- Live MyInvois submission (implemented and mock-tested, disabled until credentials exist)
- Paid subscription, WhatsApp credit, and affiliate flows
- Hosted migration and production deployment

## Next

- CI for commit `74f455ca` passed both `phase0` checks
- The `digest` search-path change is in the migration files. Do not push hosted migrations until the timestamp ledger versions are reconciled and a push is separately approved.
- Retest requisition conversion, supplier credit allocation, order fulfilment, and reversals against the migrated BMS-Accounting database. These screens have not been exercised against Supabase in this change.

## Migrations

- `202612230023_operations_schema.sql`
- `202612230024_operations_functions.sql`
- `202612230025_operations_security.sql`

These files are created only. They have not been applied to a hosted database.
