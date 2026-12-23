# Phase 3 Accounts Payable report

Phase 3 is merged into `develop` by pull request #5. The merge commit is `c06b3c5d218b1adda84b79ab567f62b0dd40e554`. Phase 3 adds the Accounts Payable backend. It does not add screens, does not submit documents to MyInvois, and does not run a hosted migration.

## Implemented features

- Supplier master, deactivation, credit-limit history, and restricted bank details.
- Purchase requisitions, purchase orders, goods received notes, and requisition conversion quantities.
- Supplier bills, duplicate invoice detection, credit notes, debit notes, and bill reversal.
- Supplier payments posted to supplier advances, then allocated to bills.
- Supplier opening balances, statements, and AP aging.

## Accounting treatment

- Supplier bill: debit expense or asset, debit recoverable input tax, credit accounts payable.
- Supplier payment: debit supplier advances, credit bank.
- Payment allocation: debit accounts payable, credit supplier advances, and recognise realised FX gain or loss when settlement rates differ.
- Tax-exclusive adjustment: net is the line amount, tax is calculated from the tax code, and gross payable is net plus tax.
- Tax-inclusive adjustment: gross payable is the supplied amount, and tax is extracted without being added again.
- Supplier credit note: debit accounts payable for the gross amount, credit expense for the net amount, and credit input tax for the tax amount.
- Supplier debit note: debit expense and input tax, credit accounts payable for the gross amount.
- A linked credit note is allocated to its bill when posted. A standalone credit note remains unallocated until `allocate_supplier_credit_result` applies it. Allocation of a standalone credit is a subledger entry because the credit-note journal has already reduced accounts payable.
- GRN posting changes received quantities only. GRNI accounting is outside this phase.
- Opening balances post debit opening equity and credit accounts payable when the AP control account is zero on the opening date. A mismatch is rejected.

## Credit exposure

- `NULL` credit limit means no configured limit.
- `0` means no credit is permitted.
- A positive amount is the maximum permitted exposure.
- Exposure is open bills plus unlinked debit notes, minus unallocated advances and unallocated supplier credits.
- Unallocated advances and credits reduce exposure. They do not settle a bill.
- An override requires `ap.credit.override` and a reason. Owner and admin receive that permission. An accountant does not.

## Aging

AP aging reports gross outstanding bills, unallocated supplier credits, allocated credits, and net AP exposure. Standalone credits are not applied to unrelated bills. Unallocated advances are reported separately and are not offset against bills. Net functional exposure reconciles to the AP control account.

## Security

AP records are company-scoped. Database functions re-check permissions. Bank details are hidden unless `ap.bank_details.read` is granted. Posted bills, payments, adjustments, and goods receipts are guarded against destructive edits. API routes return typed outcomes and do not return database error text.

## API

- `GET/POST /api/ap/suppliers`
- `GET/PATCH /api/ap/suppliers/[id]`
- `POST /api/ap/requisitions`
- `PATCH /api/ap/requisitions/[id]`
- `POST /api/ap/requisitions/[id]/submit`
- `POST /api/ap/requisitions/[id]/approve`
- `POST /api/ap/requisitions/[id]/reject`
- `POST /api/ap/requisitions/[id]/convert`
- `POST /api/ap/purchase-orders`
- `PATCH /api/ap/purchase-orders/[id]`
- `POST /api/ap/purchase-orders/[id]/submit`
- `POST /api/ap/purchase-orders/[id]/approve`
- `POST /api/ap/purchase-orders/[id]/cancel`
- `POST /api/ap/goods-receipts`
- `POST /api/ap/goods-receipts/[id]/post`
- `POST /api/ap/goods-receipts/[id]/reverse`
- `POST /api/ap/bills`
- `POST /api/ap/bills/[id]/post`
- `POST /api/ap/bills/[id]/reverse`
- `POST /api/ap/adjustments`
- `POST /api/ap/adjustments/[id]/post`
- `POST /api/ap/adjustments/[id]/reverse`
- `POST /api/ap/adjustments/[id]/allocate`
- `POST /api/ap/payments`
- `POST /api/ap/payments/[id]/post`
- `POST /api/ap/payments/[id]/allocate`
- `POST /api/ap/payments/[id]/allocations/[allocationId]/unallocate`
- `POST /api/ap/payments/[id]/reverse`
- `POST /api/ap/opening-balances`
- `POST /api/ap/opening-balances/[id]/post`
- `POST /api/ap/opening-balances/[id]/reverse`
- `GET /api/ap/statements`
- `GET /api/ap/aging`

## Tests

- `npm test`: 37 tests passed
- `npm run typecheck`: passed
- `npm run lint`: passed
- `npm run build`: passed
- `npm run test:db`: Phase 0, Phase 1, Phase 2, and Phase 3 migration tests passed.

## Reporting

Supplier statements keep document-currency balances separate and report a MYR functional summary from posted recognition amounts. Outstanding MYR on each row is the remaining carrying amount from the bill journal and later allocation journals.

AP aging detail reports each open document with its document currency, original rate, outstanding document amount, and outstanding MYR carrying amount. Aging buckets and the reconciliation summary use MYR only. The reconciliation difference is reported and is not forced to zero.

## Limitations

- Unrealised FX revaluation is not implemented. Open foreign-currency balances stay at their posted carrying amounts.
- Historical as-of reports can disagree with the ledger after a later payment reversal, because a reversed payment has no reversal date and the reversing journal uses the original payment date.
- Bill reversal currently stores `reversed_at` using the current timestamp, while the reversing journal uses the original bill date. This can cause inconsistencies between document reversal status and historical accounting reports. A future AP hardening change should introduce consistent reversal effective-date semantics. The original posted bill and journal records must remain immutable. This issue has not been fixed.
- A linked debit note is included in the bill outstanding amount and also appears as its own statement row.
- Inventory subledger accounting is not included.
- No hosted migration or deployment was run.
