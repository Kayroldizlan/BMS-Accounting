# Phase 2.1 completion report

Phase 2.1 hardens the Accounts Receivable backend. It does not add screens, does not start Accounts Payable, and does not run a hosted migration.

## Fulfilment

Sales order fulfilment is recorded in `sales_order_fulfilments` and `sales_order_fulfilment_lines`. The database locks the sales order, rejects a cancelled or fully fulfilled order, and rejects a quantity above the remaining quantity. Fulfilment does not create a journal and does not increase invoiced quantity.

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

Existing rows with credit limit `0` are converted to `NULL`, because Phase 2 stored `0` as the default for an unconfigured limit.

## Accounting review

Invoice posting still debits accounts receivable and credits revenue and output tax through `post_journal_authorized`. A receipt still credits customer advances until allocation. Allocation then credits accounts receivable. This is the Phase 2 treatment and was not changed. Fulfilment does not recognize revenue.

## MyInvois

Mapping, outbox queue, retry records, and status storage remain in place. Accounting status, submission status, and LHDN validation status stay separate. Version 1.1 digital signature and live submission are still incomplete. No document was submitted to LHDN.

## Tests

- `npm test`: 24 tests passed
- `npm run typecheck`: passed
- `npm run lint`: passed
- `npm run build`: passed
- `npm run test:db`: Phase 0, Phase 1, and Phase 2 migration tests passed, including fulfilment and credit-limit concurrency

## Migration

`202612230012_phase2_1_ar_hardening.sql` was applied only to the disposable local test database.
