# Phase 3.1 AP accounting hardening report

Phase 3.1 makes AP reversal dates consistent with historical reports. It does not change migrations `202612230001` through `202612230021`, and it does not run a hosted migration.

## What changed

- A reversing journal is posted on the reversal effective date, which defaults to the current date.
- The original posted journal stays in place and is marked reversed.
- Supplier bills, adjustments, payments, and opening batches store `reversed_on`.
- Historical statements, aging, and reconciliation include a document until its reversal effective date.
- A linked debit note remains part of the bill outstanding amount. Its statement row is marked as included in the linked bill and reports zero outstanding, so the amount is not presented twice.

## Accounting

Reversal no longer rewrites history on the original document date. An as-of date before the reversal still shows the original posted balance. An as-of date on or after the reversal excludes the reversed document. The AP control account uses the same reversal journal date.

## Limitations

- Unrealised FX revaluation is not implemented.
- The reversal effective date is the current date. A caller cannot choose a different open-period date in this phase.
- No hosted migration or deployment was run.
