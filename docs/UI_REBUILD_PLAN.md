# UI rebuild plan

Date: 2026-12-24. Branch: `cursor/phase-3-1-ap-hardening-7ba1`.

This plan rebuilds the main SME accounting flows in BMS-Accounting with this project's own design and code. Behavioural reference comes from a read-only study of another product. That study does not prove that product's backend or database.

## Audit summary

Implemented in the database and API, without ERP screens:

- Phase 0 tenancy, auth, roles, branches, audit
- Phase 1 chart of accounts, fiscal years, journals, ledger, trial balance, period close
- Phase 2/2.1 customers, quotations, sales orders, invoices, credit/debit notes, receipts, statements, AR aging
- Phase 3/3.1 suppliers, requisitions, purchase orders, goods receipts, bills, adjustments, payments, statements, AP aging

Not implemented before this rebuild:

- Application screens for the modules above
- Default chart of accounts bootstrap
- Inventory quantities and stock movements
- Cash expenses, transfers, daily close, bank reconciliation
- Assets, capital, drawings, loans, other income
- Profit and loss, balance sheet, cash flow, cash/bank book
- Import preview, subscription, and add-on status screens

Existing UI covered only sign-in, company onboarding, and Phase 0 settings.

## Dependencies

1. App shell, Malay locale, period filters, dashboard from live queries
2. Settings and master data, including chart bootstrap and AR/AP account mapping
3. Sales and AR screens on existing AR functions
4. Purchases and AP screens on existing AP functions
5. Daily operations that post through `post_journal_authorized`
6. Inventory and document numbering
7. Assets, capital, and other equity movements
8. Reports computed from posted journal lines
9. Staff matrix, import preview, and inactive integration pages

## Accounting constraints kept

- MYR, financial year 1 April to 31 March
- Double-entry, balanced journals, atomic posting
- Posted records immutable; corrections by reversal
- Company isolation through RLS
- No journal posting from the browser
- No copied proprietary code, text, or assets

## Assumptions

- Cash sales post immediately to cash or bank and revenue. They do not create a receivable.
- Goods receipt still updates purchase-order quantities only. Stock quantity increases when a stock receipt is posted against a tracked product.
- Menu access follows existing role permissions. A second per-menu ACL is not introduced.
- Language preference is stored in a first-party cookie.
- Subscription, WhatsApp credit, affiliate, and live MyInvois remain inactive until configured.
