# Development log

## 2026-12-23 — Phase 0

### Completed

- Inspected the starting repository and established a separate Next.js application for this ERP.
- Inspected the official LHDN MyInvois SDK, including environment hosts, login, taxpayer lookup, submission, retrieval, cancellation, rejection, polling, and rate limits.
- Inspected current Next.js App Router, Supabase SSR, and shadcn/ui installation guidance.
- Created the standalone Next.js application.
- Added the design system, responsive shell, sign-in, sign-up, and setup screens.
- Added company, branch, member, role, and security screens for authenticated use.
- Added Phase 0 migrations for tenancy, permissions, audit, period locks, document sequences, and the MyInvois outbox.
- Added row-level security and database tests for company isolation.
- Added server-only MyInvois client architecture with sandbox and production separation.
- Added unit tests for money, the financial year, permissions, and MyInvois status rules.

### Not done

- No hosted Supabase project was connected.
- No migration was applied to a remote or production database.
- No deployment was performed.
- Journal posting, chart of accounts, source documents, and reports were not built.
- The MyInvois outbox worker is designed in the schema and retry rules; scheduled processing waits for Phase 1 source documents.
- Member invitation delivery is not built. Phase 0 lists memberships and enforces role permissions.

### Outstanding

1. Review and approve Phase 0.
2. Provision a Supabase project and apply Phase 0 migrations only after approval.
3. Phase 1 accounting core is implemented in code. Hosted migrations are still unapplied.

## 2026-12-23 — Repository cleanup

- Removed the previous accounting application, its workflows, and its documentation.
- Moved the ERP to the repository root.
- Fixed CI typechecking so it does not depend on generated Next.js route types.

## 2026-12-23 — Phase 1 accounting core

### Completed

- Added chart of accounts, fiscal years, fiscal periods, journals, reversals, and attachments.
- Added atomic posting, reversal, opening balances, period lock, close, and reopen.
- Added general ledger and trial balance functions over posted journals.
- Added server API routes and Zod validation. No accounting screens were added.
- Added database tests for posting, imbalance, isolation, locking, reversal, ledger, trial balance, opening balances, close, and concurrent posting.

### Not done

- No migration was applied to a hosted or production database.
- No deployment was performed.
- Source documents and report screens were not built.
- `pending_approval` was not added because no approval architecture exists.
- The Phase 1 completion report is in `docs/PHASE1_REPORT.md`.

## 2026-12-23 — Phase 1 hardening

- Stream SQL into `psql` so the GitHub Actions database test does not require the postgres OS user to read the workspace.
- Separate `journal.post`, `journal.reverse`, and `opening_balance.post` so each posting path checks its own permission.
- Tighten security-definer search paths, ledger company filters, opening-balance dating, and sequential period close.
- Add tests for those permission and accounting checks.

## 2026-12-23 — Phase 2 accounts receivable

### Completed

- Added company-scoped customers, payment terms, tax codes, quotations, sales orders, invoices, credit notes, debit notes, receipts, allocations, refunds, and customer opening balances.
- Posted AR documents through the existing `post_journal_authorized` function in the same transaction as the source document.
- Added customer statements, AR aging, and AR control-account reconciliation.
- Added MyInvois mapping, validation, outbox queue, attempt history, and status recording. Live submission remains disabled.
- Added AR API routes, permissions, row-level security, and database tests.

### Not done

- No AR screens were added.
- No migration was applied to a hosted or production database.
- No live MyInvois document was submitted.
- Version 1.1 digital signature is still outstanding.

## 2026-12-23 — Phase 2.1 accounts receivable hardening

- Added sales order fulfilment records, fulfilment and reversal functions, and the fulfilment API.
- Changed credit-limit semantics so `NULL` means no limit, `0` means no credit, and a positive amount is the maximum exposure.
- Added an audited credit-limit override for owners and administrators.
- Updated Phase 1 and Phase 2 documentation. No hosted migration was run.

## 2026-12-23 — Phase 2.1 review remediation

- Recorded Phase 2 zero credit limits before converting them to `NULL`.
- Required a reused fulfilment idempotency key to match the original request hash.
- Added credit-position reporting and database tests for fulfilment reversal, company isolation, and credit-limit cases.
- No hosted migration was run.

## 2026-12-23 — Phase 2.1 final hardening

- Rejected fulfilment retries whose idempotency key belongs to a reversed fulfilment.
- Returned typed fulfilment and reversal outcomes, including HTTP 200, 201, 404, and 409.
- Required a reversal to belong to the sales order in the request.
- Recorded customer credit-limit changes with NULL and zero kept distinct.
- Kept the Phase 2 rule that an order can be invoiced up to the ordered quantity before fulfilment.
- No hosted migration was run.
