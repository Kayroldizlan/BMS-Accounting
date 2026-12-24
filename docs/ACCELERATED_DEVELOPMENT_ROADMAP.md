# Accelerated development roadmap

Audit date: 2026-12-24. Baseline: `develop` at `f95d6ba6c5bc75975a74cf468e641586ba1ca655`. Pull requests #1 through #6 are merged and closed. No pull request is open.

Migrations `202612230001` through `202612230021` are present and sequential. They have not been applied to a hosted, staging, or production database.

## Module inventory

| Module | Status | Evidence |
| --- | --- | --- |
| Phase 0 foundation, auth, RLS, storage | Merged | PR #1 |
| Phase 1 accounting core | Merged | PR #2. Journals, periods, trial balance, general ledger |
| Phase 2 accounts receivable | Merged | PR #3 |
| Phase 2.1 AR hardening | Merged | PR #4 |
| Phase 3 accounts payable | Merged | PR #5, merge commit `c06b3c5d` |
| Phase 3 documentation | Merged | PR #6, develop `f95d6ba6` |
| Phase 3.1 AP accounting hardening | In Progress | Branch `cursor/phase-3-1-ap-hardening-7ba1` |
| Phase 4 inventory and stock | Not started | GRN updates quantities only and posts no journal |
| Phase 5 MyInvois | Not started | Mapper and queue exist. Signature, live submit, and polling do not |
| Phase 6 financial reporting | Partial | Trial balance and general ledger exist. P&L, balance sheet, and cash flow do not |
| Phase 7 bank and cash | Not started | Bank accounts exist only as chart accounts and payment posting |
| Phase 8 budget and control | Not started | Cost centre is a free-text field only |
| Phase 9 integration and UAT | Not started | Depends on Phases 3.1 through 8 |
| Phase 10 UI and production readiness | Not started | Backend APIs exist. ERP screens do not |

## Remaining phases and dependencies

1. Phase 3.1 must finish before inventory and reporting rely on AP historical balances.
2. Phase 4 inventory depends on Phase 3 purchase orders, goods receipts, and supplier bills, and on Phase 2 sales invoices.
3. Phase 5 MyInvois depends on posted AR documents and official API verification. Sandbox only until approval.
4. Phase 6 reporting depends on the general ledger plus AR, AP, and inventory subledgers.
5. Phase 7 bank reconciliation depends on posted bank journals from AR, AP, and later cash transfers.
6. Phase 8 budgets depend on posted actuals and cost centres.
7. Phase 9 UAT depends on Phases 3.1 through 8.
8. Phase 10 UI follows backend completion.

## Reuse

- `post_journal_authorized` remains the only posting path.
- AP and AR allocation, reversal, aging, and statement functions stay in PostgreSQL.
- Server-only services in `src/lib` and routes in `src/app/api` stay the API pattern.
- Disposable database tests in `scripts/test-migrations.sh` remain the regression harness.

## Critical blockers and risks

- Bill reversal stores `reversed_at` as the current timestamp, while the reversing journal uses the original bill date.
- Reversed supplier payments have no reversal effective date.
- A linked debit note is included in the bill outstanding amount and also shown as its own statement row.
- Unrealised FX revaluation is not implemented. Open foreign-currency balances stay at posted carrying amounts.
- GRN has no inventory or GRNI journal. Phase 4 must define that treatment explicitly.
- MyInvois version 1.1 signing and live submission are not implemented.
- No hosted migration has been approved.

## Recommended order

1. Phase 3.1 AP accounting hardening.
2. Phase 4 inventory, weighted average first, with a ledger that can accept FIFO later.
3. Phase 5 MyInvois sandbox.
4. Phase 6 financial reporting reconciled to the general ledger.
5. Phase 7 bank and cash.
6. Phase 8 budgets.
7. Phase 9 UAT.
8. Phase 10 UI.

## Acceptance criteria

A phase is complete only when its workflow, accounting entries, permissions, company isolation, audit history, and automated tests pass. Tables or screens alone are not completion.

## Automated tests

Every phase runs `npm test`, `npm run typecheck`, `npm run lint`, `npm run build`, and `npm run test:db`. Database tests must keep the Phase 0 through current-phase confirmation line. Monetary checks use `NUMERIC`, not floating point.
