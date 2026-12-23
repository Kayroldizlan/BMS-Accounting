# Accounts receivable architecture

Phase 2 adds company-scoped accounts receivable on the Phase 1 accounting core. Screens are not part of this phase.

## Flow

1. Customer master data is created per company.
2. A quotation may be accepted and converted once into a sales order.
3. A sales order may be invoiced in part. Invoiced quantity cannot exceed ordered quantity.
4. A draft invoice is calculated in PostgreSQL with `NUMERIC`.
5. Posting creates a draft journal and calls `post_journal_authorized` in the same transaction.
6. Credit notes, debit notes, receipts, allocations, and refunds post through the same journal function.
7. Statements and aging read posted documents only.

Quotations and sales orders do not create journals.

## Receipt treatment

An unallocated receipt debits bank or cash and credits customer advances. Allocation then debits customer advances and credits accounts receivable. This keeps an advance payment out of the receivable control account until it settles an invoice or debit note.

A realised foreign-exchange difference is posted on allocation when the receipt rate differs from the invoice rate.

## Opening balances

Customer opening balances reuse the accounting journal engine. If the AR control account is zero, posting creates the opening journal. If the control account already equals the customer total, the subledger is recorded against the existing opening journal and no second AR journal is posted. A mismatch is rejected.

## MyInvois

Accounting status and MyInvois status are separate. The submit API validates and queues a document. It does not call LHDN. A document is marked valid only when a recorded LHDN result includes the UUID and long ID.
