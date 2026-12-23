# Phase 3 Accounts Payable report

Phase 3 adds the Accounts Payable backend. It does not add screens, does not submit documents to MyInvois, and does not run a hosted migration.

## Implemented features

- Supplier master, deactivation, credit-limit history, and restricted bank details.
- Purchase requisitions, purchase orders, and goods received notes.
- Supplier bills, duplicate invoice detection, credit notes, and debit notes.
- Supplier payments posted to supplier advances, then allocated to bills.
- Supplier opening balances, statements, and AP aging.

## Accounting treatment

- Supplier bill: debit expense or asset, debit recoverable input tax, credit accounts payable.
- Supplier payment: debit supplier advances, credit bank.
- Payment allocation: debit accounts payable, credit supplier advances, and recognise realised FX gain or loss when settlement rates differ.
- Supplier credit note: debit accounts payable, credit expense and input tax.
- Supplier debit note: debit expense and input tax, credit accounts payable.
- GRN posting changes received quantities only. GRNI accounting is outside this phase.
- Opening balances post debit opening equity and credit accounts payable when the AP control account is zero on the opening date. A mismatch is rejected.

## Security

AP records are company-scoped. Database functions re-check permissions. Bank details are hidden unless `ap.bank_details.read` is granted. Posted bills, payments, and goods receipts are guarded against destructive edits.

## API

- `GET/POST /api/ap/suppliers`
- `GET/PATCH /api/ap/suppliers/[id]`
- `POST /api/ap/bills`
- `POST /api/ap/bills/[id]/post`
- `POST /api/ap/payments`
- `POST /api/ap/payments/[id]/post`
- `POST /api/ap/payments/[id]/allocate`
- `GET /api/ap/statements`
- `GET /api/ap/aging`

## Tests

- `npm test`: 35 tests passed
- `npm run typecheck`: passed
- `npm run lint`: passed
- `npm run build`: passed
- `npm run test:db`: Phase 0, Phase 1, Phase 2, and Phase 3 migration tests passed. The Phase 3 suite covers supplier isolation, requisitions, purchase orders, partial receipt, over-receipt rejection, bill posting, duplicate invoice rejection, payment advances, allocation, realised FX loss, debit notes, aging reconciliation, statements, unauthorized create, and opening-balance posting.

## Limitations

- GRN reversal, payment reversal, unallocation, and concurrent allocation are implemented in the database. The first database suite covers the main posting path; concurrent AP allocation is not yet in the shell concurrency script.
- Purchase requisition conversion into a purchase order is not a separate API action. A purchase order can reference a requisition.
- Inventory subledger accounting is not included.
- No hosted migration or deployment was run.
