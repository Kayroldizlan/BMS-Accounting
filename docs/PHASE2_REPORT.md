# Phase 2 completion report

Phase 2 adds the accounts receivable backend to the existing Finance ERP. No AR screens were added. No hosted migration, production deploy, or live MyInvois submission was performed.

## Outcome

Local database tests, unit tests, typecheck, lint, and the production build passed. GitHub Actions is reported separately after the pull request run.

## Files created

- `supabase/migrations/202612230009_phase2_ar_schema.sql`
- `supabase/migrations/202612230010_phase2_ar_functions.sql`
- `supabase/migrations/202612230011_phase2_ar_security.sql`
- `src/lib/ar/schemas.ts`
- `src/lib/ar/service.ts`
- `src/lib/ar/http.ts`
- `src/lib/ar/myinvois.ts`
- `src/lib/myinvois/ar-mapping.ts`
- `src/app/api/ar/**`
- `tests/sql/phase2_assertions.sql`
- `tests/sql/phase2_concurrency.sql`
- `tests/ar-schemas.test.ts`
- `tests/ar-myinvois.test.ts`
- `docs/AR_ARCHITECTURE.md`
- `docs/AR_ACCOUNTING_RULES.md`
- `docs/AR_DATABASE_SCHEMA.md`
- `docs/MYINVOIS_INTEGRATION.md`
- `docs/PHASE2_IMPACT.md`
- `docs/PHASE2_REPORT.md`

## Files modified

- `src/lib/auth/permissions.ts`
- `tests/permissions.test.ts`
- `scripts/test-migrations.sh`
- `docs/MIGRATIONS.md`
- `DEVELOPMENT_LOG.md`
- `PROJECT_SPEC.md`

## Database tables created

`payment_terms`, `tax_codes`, `ar_settings`, `customers`, `customer_contacts`, `customer_addresses`, `customer_payment_terms`, `customer_credit_limits`, `customer_notes`, `sales_quotations`, `sales_quotation_lines`, `sales_quotation_revisions`, `sales_orders`, `sales_order_lines`, `sales_invoices`, `sales_invoice_lines`, `sales_invoice_adjustments`, `sales_invoice_events`, `sales_credit_notes`, `sales_credit_note_lines`, `sales_debit_notes`, `sales_debit_note_lines`, `customer_receipts`, `customer_receipt_allocations`, `customer_refunds`, `customer_refund_allocations`, `customer_opening_batches`, `customer_opening_items`, `ar_myinvois_submissions`, `ar_myinvois_attempts`.

`journal_entries` gained `source_id` and additional source types.

## Database functions created

Customer, quotation, order, invoice, credit note, debit note, receipt, allocation, refund, opening balance, statement, aging, control-balance, and MyInvois queue functions. Posting calls `post_journal_authorized`.

## API endpoints created

- `/api/ar/customers`
- `/api/ar/customers/[id]`
- `/api/ar/quotations`
- `/api/ar/quotations/[id]`
- `/api/ar/quotations/[id]/accept`
- `/api/ar/sales-orders`
- `/api/ar/sales-orders/[id]`
- `/api/ar/sales-invoices`
- `/api/ar/sales-invoices/[id]`
- `/api/ar/sales-invoices/[id]/post`
- `/api/ar/sales-invoices/[id]/cancel`
- `/api/ar/credit-notes`
- `/api/ar/credit-notes/[id]/post`
- `/api/ar/debit-notes`
- `/api/ar/debit-notes/[id]/post`
- `/api/ar/receipts`
- `/api/ar/receipts/[id]`
- `/api/ar/receipts/[id]/post`
- `/api/ar/receipts/[id]/allocate`
- `/api/ar/statements`
- `/api/ar/aging`
- `/api/ar/myinvois/submit`
- `/api/ar/myinvois/status`

## Accounting journal mappings

See `docs/AR_ACCOUNTING_RULES.md`.

## MyInvois integration status

Mapping, validation, outbox queue, attempt history, UUID, long ID, validation URL, retry, rejection, and cancellation recording are implemented. Live submission is disabled. Version 1.1 signature is not applied.

## Security and permissions

AR permissions were added and granted by role. Row-level security limits reads to the company and the relevant permission. Financial writes run in security-definer functions that re-check permission and company ownership. Posted documents are immutable except for controlled outstanding-balance and status updates.

## Tests and results

- `npm test`: 24 tests passed
- `npm run typecheck`: passed
- `npm run lint`: passed
- `npm run build`: passed
- `npm run test:db`: Phase 0, Phase 1, and Phase 2 migration tests passed, including concurrent invoice posting and concurrent receipt allocation

## Known issues

- Live MyInvois submission and version 1.1 digital signature are not implemented.
- The mapper keeps monetary values as exact decimal strings. Official sample JSON uses numeric literals, so a later submission encoder must emit those decimals without changing the stored amounts.
- Phase 2 originally treated a customer credit limit of zero as no enforced limit. Phase 2.1 records those zero values and converts them to `NULL`. After that conversion, `NULL` means no configured limit, `0` means no credit, and a positive amount is the maximum exposure.
- Mixed-currency statements stay in document currency. Aging also returns a functional MYR total.
- Receipt posting credits customer advances first. Allocation then clears accounts receivable.

## Outstanding tasks

1. Review and approve Phase 2.
2. Apply migrations to a hosted database only after approval.
3. Complete the MyInvois signature and submission worker before any live submission.
4. AR screens remain a later phase.

## Migration status

Phase 2 migrations were applied only to the disposable local test database. They have not been applied to a hosted or production database.
