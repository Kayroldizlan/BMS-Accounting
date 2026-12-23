# AR accounting rules

Functional currency is MYR. Amounts are `NUMERIC(20,4)`. Exchange rates are `NUMERIC(20,8)`.

## Calculation

- Exclusive price: line net = quantity × unit price − discount; tax = line net × tax rate.
- Inclusive price: line total = quantity × unit price − discount; line net = line total / (1 + tax rate); tax = line total − line net.
- A document discount is allocated across lines in proportion to line net. The last line receives the rounding remainder. Tax is recalculated after that allocation.
- Tax rates come from the company tax code. A client-supplied rate is not authoritative.

## Journals

| Document | Debit | Credit |
| --- | --- | --- |
| Sales invoice | Accounts receivable, functional total | Sales revenue, functional subtotal; output tax, remainder |
| Credit note | Sales revenue and output tax | Accounts receivable |
| Debit note | Accounts receivable | Sales revenue and output tax |
| Receipt, before allocation | Bank or cash | Customer advances |
| Receipt allocation | Customer advances | Accounts receivable; FX gain or FX loss for the rate difference |
| Refund of unallocated receipt | Customer advances | Bank |
| Customer opening balance, when AR control is zero | Accounts receivable | Opening equity |

Invoice posting and journal posting are one transaction. A failed journal leaves the invoice unposted. A posted invoice cannot be posted again.

Posted invoices are corrected with credit notes or debit notes. Posted receipts are cancelled by reversal after allocations are removed.

## Reports

Statements include posted invoices, credit notes, debit notes, receipts, and refunds. Draft and cancelled documents are excluded.

Aging uses due date and outstanding amount. Buckets are current, 1–30, 31–60, 61–90, and over 90 days. Functional aging is expected to equal the AR control account when every open receivable is an invoice, an opening invoice, or an unlinked debit note, and receipts have been allocated or left in advances.

## Fulfilment and credit

Sales order fulfilment records quantity only. It does not create a journal and does not recognize revenue.

An invoice created from a sales order may be raised up to the ordered quantity, including before fulfilment. This keeps the Phase 2 advance-invoice and progress-billing path. Partial invoicing is allowed, and invoiced quantity cannot exceed ordered quantity. A later delivery-based rule, where invoiced quantity cannot exceed fulfilled quantity, is a separate controlled feature and is not enabled here. Reversal still cannot reduce fulfilled quantity below invoiced quantity.

Customer credit limits:

- `NULL` means no limit is configured.
- `0` means no credit is allowed.
- A positive amount is the maximum exposure.

Credit exposure is kept separate from payment:

- Outstanding receivables are posted invoice balances and unlinked debit-note balances.
- Unallocated advances are posted receipts that have not been allocated. These are the available prepaid funds.
- Allocated receipts have already reduced invoice outstanding. They are not subtracted again.
- Credit exposure is outstanding receivables minus available prepaid funds.
- Remaining credit is the configured limit minus credit exposure. A `NULL` limit has no remaining-credit ceiling.

A zero limit permits a sale only when available prepaid funds keep credit exposure at or below zero. That cash-backed sale is not an extension of credit. The invoice stays outstanding until the advance is allocated. An allocated receipt cannot fund a later sale. An authorized override requires `ar.credit.override` and an audit reason. An accountant cannot override.
