# Correction paths

Updated on 2026-12-28. Migration `202612280028_document_corrections` adds cancellation and reversal for credit notes and the operations documents. Posted records stay immutable. A correction adds a linked record and, for a reversal, an offsetting journal.

## How a correction works

Each page listed below has a correction panel. The user picks a draft or posted record, enters a date and a reason, and submits. The server action checks the permission and calls `correct_document(type, id, action, effective_date, reason)`.

1. The source row is locked for the whole transaction.
2. The permission for that document type and action is checked in the database.
3. A reason of 1 to 500 characters is required.
4. A draft can only be cancelled. A posted record can only be reversed. A second correction is rejected with `document is already corrected`.
5. A reversal date must be on or after the original date and inside an open fiscal period.
6. The reversal journal swaps the debit and credit of every original line. It is linked through `reversal_of_id` and `journal_reversals`, and the original journal is marked `reversed`.
7. Related subledger balances are restored in the same transaction.
8. An immutable `document_corrections` row stores the source, action, reason, effective date, user, and both journals.
9. `audit_events` receives `<type>.cancelled` or `<type>.reversed`, plus `journal.reversed` when a journal is reversed.

The panel also lists earlier corrections with the user and a link to the reversal journal.

## Document corrections

| Document | Page | Cancel draft | Reverse posted | Effect of reversal |
| --- | --- | --- | --- | --- |
| Credit note | `/app/sales/credit-notes` | `ar.credit_note.create` | `ar.credit_note.reverse` | Restores the invoice outstanding balance and status, adds a `credit_note_reversal` adjustment and a `credit_reversed` invoice event |
| Stock movement | `/app/inventory/stock` | Not applicable | `ops.reverse` | Restores `products.quantity_on_hand` and reverses the movement journal when one exists |
| Fixed asset | `/app/assets` | `ops.asset.manage` | `ops.reverse` | Reverses the acquisition journal once no depreciation remains |
| Asset depreciation | `/app/assets` | Not applicable | `ops.reverse` | Reduces `accumulated_depreciation` and reverses the depreciation journal |
| Equity, drawings, loans, other income | `/app/equity` | `ops.equity.post` | `ops.reverse` | Reverses the event journal |
| Cash sale | `/app/sales/cash` | `ops.cash_sale.post` | `ops.reverse` | Reverses the sale journal and the linked stock movement together |
| Transfer | `/app/transfers` | `ops.transfer.post` | `ops.reverse` | Reverses the transfer journal |
| Expense and payment voucher | `/app/expenses`, `/app/vouchers` | `ops.expense.create` | `ops.reverse` | Reverses the expense journal |
| Daily closing | `/app/daily-close` | Not applicable | `ops.reverse` | Reverses any variance journal and allows a new closing for the same date |

`ops.reverse` and `ar.credit_note.reverse` are granted to owner, admin, and accountant.

## Supporting controls

- Triggers on the nine document tables reject edits and deletes of posted, cancelled, and reversed records. A status change to cancelled or reversed requires a matching `document_corrections` row. A posted fixed asset may change only its accumulated depreciation.
- Credit note lines are locked once the note leaves draft.
- A credit note cannot be dated before its invoice, and credited tax cannot exceed the tax on the invoice and its linked debit notes. The credit note form accepts the tax included in each line.
- A credit note that is queued, submitted, or valid in MyInvois cannot be reversed, and only a posted credit note can be queued.
- Reversing a stock receipt is rejected when stock would go negative. Stock movements and daily closings always require an open period, including zero-cost movements without a journal.
- A stock movement created by a cash sale is reversed only through that sale. Its correction is stored as a child of the sale correction.
- Depreciation is stored in `asset_depreciations`, must be on or after acquisition, and cannot exceed cost less residual value. A draft asset can be posted later from the assets page.
- Cash sales, transfers, equity events, and posted expenses and assets are created and posted in one call through the `record_*` functions, so a failed post leaves no draft.
- Any journal matched to a bank statement line cannot be reversed. Unmatch it on `/app/reconciliation` first. Matching and unmatching are audited.
- `reverse_journal` accepts only manual and opening-balance journals. Other journals link to their source page.
- Client-created journal drafts must be manual journals without a source or reversal link.
- Customer statements keep a reversed credit note on its original date and add a `credit_note_reversal` debit on the reversal date.

## Other existing paths

| Flow | Database function | Trail |
| --- | --- | --- |
| Draft journal | `cancel_draft_journal` | Audit event |
| Posted manual or opening-balance journal | `reverse_journal` | Reversal journal, `journal_reversals`, `journal.reversed` |
| Draft or approved invoice | `cancel_sales_invoice` | `sales_invoice_events` row `cancelled` and audit event `invoice.cancelled` |
| Posted invoice with an outstanding balance | `create_credit_note` and `post_credit_note` | Credit note journal, `sales_invoice_adjustments`, `sales_invoice_events` row `credited` |
| Customer receipt | `unallocate_customer_receipt`, `cancel_customer_receipt` | Reversal journal and `receipt.cancelled` |
| Payables | `reverse_supplier_bill_result`, `reverse_supplier_payment_result`, `reverse_goods_received_note_result`, `reverse_supplier_adjustment_result` | AP reversal journals and audit events |

## Limitations

- A correction reverses the whole document. To change part of it, reverse it and enter a replacement.
- Sales debit notes and customer refunds have no reversal path.
- A fully paid invoice cannot be credited directly. Unallocate its receipt first, then credit the restored balance.
- Asset disposal is not implemented. An asset code stays reserved after the asset is cancelled or reversed.
- Depreciation posted before migration 028 has no `asset_depreciations` row, so it and its asset cannot be reversed through this flow.
- Receipt cancellation reverses on the original receipt date, so that period must still be open.
- The UI does not create or select tax codes. Invoice lines entered in the UI carry no tax, so credit note tax applies only to invoices taxed through the API.
- Corrections cannot be undone. Enter a new document if a correction was made in error.
