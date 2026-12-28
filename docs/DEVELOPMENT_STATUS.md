# Development status

Baseline verified on 2026-12-24. Local `develop` and `origin/develop` are `f95d6ba6c5bc75975a74cf468e641586ba1ca655`.

| Module | Status | Branch | PR | Merge commit | Migrations |
| --- | --- | --- | --- | --- | --- |
| Phase 0 | Merged | `cursor/phase-0-malaysia-erp-7ba1` | #1 | recorded on PR #1 | 001-003 |
| Phase 1 | Merged | `cursor/phase-1-accounting-core-7ba1` | #2 | recorded on PR #2 | 004-008 |
| Phase 2 | Merged | `cursor/phase-2-accounts-receivable-7ba1` | #3 | recorded on PR #3 | 009-011 |
| Phase 2.1 | Merged | `cursor/phase-2-1-ar-hardening-7ba1` | #4 | recorded on PR #4 | 012-014 |
| Phase 3 | Merged | `cursor/phase-3-accounts-payable` | #5 | `c06b3c5d218b1adda84b79ab567f62b0dd40e554` | 015-021 |
| Phase 3 docs | Merged | `cursor/phase-3-merged-docs-7ba1` | #6 | `f95d6ba6c5bc75975a74cf468e641586ba1ca655` | none |
| Phase 3.1 | PR Open | `cursor/phase-3-1-ap-hardening-7ba1` | https://github.com/Kayroldizlan/BMS-Accounting/pull/7 | | 022 |
| Phase 4 | In progress | `cursor/phase-3-1-ap-hardening-7ba1` | | | 023-025 created, not applied |
| Phase 5 | Not started | | | | |
| Phase 6 | Partial | `cursor/phase-3-1-ap-hardening-7ba1` | | | P&L, balance sheet, cash flow functions created |
| Phase 7 | Partial | `cursor/phase-3-1-ap-hardening-7ba1` | | | Cash book, transfers, daily close, statement matching |
| Phase 8 | Not started | | | | |
| Phase 9 | Not started | | | | |
| Phase 10 | In progress | `cursor/phase-3-1-ap-hardening-7ba1` | | | ERP screens added; hosted migration not run |

## 2026-12-28 update

Branch `cursor/local-demo-auth-7ba1` adds report fixes, document corrections, and MyInvois profile entry. Migrations through `202612280029` are applied to hosted project `biyzbxehjahrgitpchtx`. The application is not deployed.

The same branch adds MyInvois XML signing, queue processing, and actions, tested with mocks only, and browser role tests for all six roles. Migration `202612280030` is tested locally and awaits approval for the hosted project.

## Known limitations

- Unrealised FX revaluation is not implemented.
- AP reversal effective dates are not yet consistent with historical reports.
- MyInvois submission has not been verified against the LHDN sandbox.
- Budgets, paid subscription, and external add-ons are not implemented.
- No application deployment has been run.
- See `docs/CORRECTION_GAPS.md` for correction limits.
- See `docs/UI_REBUILD_STATUS.md` for screen coverage and assumptions.

## Test commands

- `npm test`
- `npm run typecheck`
- `npm run lint`
- `npm run build`
- `npm run test:db`
- `npm run test:e2e`
