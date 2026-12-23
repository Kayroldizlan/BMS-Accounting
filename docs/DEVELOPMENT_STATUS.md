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
| Phase 4 | Not started | | | | |
| Phase 5 | Not started | | | | |
| Phase 6 | Not started | | | | |
| Phase 7 | Not started | | | | |
| Phase 8 | Not started | | | | |
| Phase 9 | Not started | | | | |
| Phase 10 | Not started | | | | |

## Known limitations

- Unrealised FX revaluation is not implemented.
- AP reversal effective dates are not yet consistent with historical reports.
- Inventory, live MyInvois, full financial statements, bank reconciliation, and budgets are not implemented.
- No hosted migration or production deployment has been run.

## Test commands

- `npm test`
- `npm run typecheck`
- `npm run lint`
- `npm run build`
- `npm run test:db`
