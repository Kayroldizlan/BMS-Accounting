# Phase 2.1 completion report

Phase 2.1 hardens the Accounts Receivable backend. It does not add screens, does not start Accounts Payable, and does not run a hosted migration.

## Fulfilment

Sales order fulfilment is recorded in `sales_order_fulfilments` and `sales_order_fulfilment_lines`. The database locks the sales order, rejects a cancelled or fully fulfilled order, and rejects a quantity above the remaining quantity. Fulfilment does not create a journal and does not increase invoiced quantity.

When an idempotency key is supplied, the fulfilment stores a SHA-256 hash of the sales order, fulfilment date, and the order lines and quantities in normalized order. A retry with the same key and the same request returns the original active fulfilment. A retry with a different order, line, quantity, or date returns `conflict`. A retry whose key belongs to a reversed fulfilment returns `reversed` and does not create a new fulfilment. The reversed record and its idempotency key are kept. A new key can create another fulfilment when quantity remains. The fulfilment and its request hash are committed in the same transaction.

The fulfilment API returns HTTP 201 for a new fulfilment, HTTP 200 for an active replay, and HTTP 409 for a conflict or a reversed replay. The reversal API checks that the fulfilment belongs to the sales order in the URL. A missing or cross-company record returns HTTP 404. A fulfilment from another order, or a fulfilment that is already reversed, returns HTTP 409.

API:

- `POST /api/ar/sales-orders/[id]/fulfil`
- `POST /api/ar/sales-orders/[id]/fulfilments/[fulfilmentId]/reverse`
- `GET /api/ar/sales-orders/[id]` returns remaining quantity and fulfilment records

## Credit limit

- `NULL`: no credit limit is configured.
- `0`: no credit is allowed.
- A positive amount: maximum credit exposure.

Exposure is outstanding invoice balances, plus unlinked debit-note balances, minus unallocated posted receipts. Invoice and debit-note posting lock the customer credit-limit row before checking exposure.

An owner or administrator may override the limit with `ar.credit.override` and a reason. The override is written to the audit log. An accountant cannot override.

Phase 2 stored every credit limit of `0` as the unconfigured default. The Phase 2 posting check enforced a limit only when the stored amount was greater than zero, so a stored zero was never a genuine no-credit restriction. Migration `202612230012` writes each affected customer, company, and original value to `customer_credit_limit_conversions`, then converts those rows to `NULL`. No hosted customer data existed to classify separately. New customers default to `NULL` unless a limit is supplied.

Credit exposure is outstanding receivables minus unallocated posted advances. Allocated receipts reduce outstanding receivables and are not subtracted again. A zero limit allows a sale only when available prepaid funds keep exposure at or below zero. The invoice remains outstanding until allocation.

## Accounting review

Invoice posting still debits accounts receivable and credits revenue and output tax through `post_journal_authorized`. A receipt still credits customer advances until allocation. Allocation then credits accounts receivable. This is the Phase 2 treatment and was not changed. Fulfilment does not recognize revenue.

## MyInvois

Mapping, outbox queue, retry records, and status storage remain in place. Accounting status, submission status, and LHDN validation status stay separate. Version 1.1 digital signature and live submission are still incomplete. No document was submitted to LHDN.

## Review remediation

- A reused fulfilment idempotency key returns the original fulfilment only when the order, date, lines, and quantities match. A different payload raises `fulfilment idempotency conflict`.
- The company-isolation test uses a real Phase Two A order and line, expects `permission denied: ar.order.create`, and confirms Phase Two A quantities are unchanged and Phase Two B cannot read the fulfilment.
- The viewer fulfilment test requires `permission denied: ar.order.create` and confirms no quantity or fulfilment record changed.
- Fulfilment reversal tests cover full reversal, partial reversal, reversal above invoiced quantity, reversal below invoiced quantity, a second reversal, unauthorized reversal, and cross-company reversal.

## Accounting review

- Invoice posting still creates the journal and posts it with `post_journal_authorized` in the same transaction.
- A posted invoice with a journal cannot be posted again. The posted-source unique index remains in place.
- Posted AR documents remain immutable under the Phase 2 guards.
- Credit checks lock the customer credit-limit row. Concurrent posting above the limit allows only one success.
- `ar.credit.override` is granted to owner and administrator only. An accountant override is rejected, and a successful override writes `credit.override`.
- Fulfilment company access is enforced by `require_permission` and row-level security.
- Fulfilment does not create a journal and does not increase invoiced quantity. Reversal cannot reduce fulfilled quantity below invoiced quantity.

## Credit-limit audit and invoice policy

Customer credit-limit changes write `customer.credit_limit.updated` in the same transaction as the customer update. The event records the customer, company, previous limit, new limit, source, and ordinary-update kind. JSON `null` and `0` stay distinct. An update that does not change the limit does not write that event. `ar.credit.override` is unchanged and remains a posting override, not a customer-limit edit.

An invoice from a sales order can still be raised up to the ordered quantity before fulfilment. That Phase 2 rule was kept so advance invoicing and progress billing remain possible. Delivery-based invoicing is documented as a later controlled feature.

## Tests

- `npm test`: 31 tests passed
- `npm run typecheck`: passed
- `npm run lint`: passed
- `npm run build`: passed
- `npm run test:db`: Phase 0, Phase 1, and Phase 2 migration tests passed, including fulfilment idempotency, reversal, company isolation, credit-limit, and concurrency checks

## Migration

`202612230012_phase2_1_ar_hardening.sql`, `202612230013_phase2_1_remediation.sql`, and `202612230014_phase2_1_final_hardening.sql` were applied only to the disposable local test database. Migrations `202612230001` through `202612230011` were not modified. `202612230012` was corrected on this unmerged branch so the zero-limit conversion is recorded before the values change. No hosted migration was run.

## Outstanding

- PR #4 remains open for review and is not merged.
- Staging Supabase migration after approval.
- MyInvois signing and sandbox submission.
- Accounts Payable and accounting screens remain later work.
