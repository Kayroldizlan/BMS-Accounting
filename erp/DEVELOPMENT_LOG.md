# Development log

## 2026-12-23 — Phase 0

### Completed

- Inspected the repository. It is a fork of Frappe Books and is not the target architecture.
- Inspected the official LHDN MyInvois SDK, including environment hosts, login, taxpayer lookup, submission, retrieval, cancellation, rejection, polling, and rate limits.
- Inspected current Next.js App Router, Supabase SSR, and shadcn/ui installation guidance.
- Created the standalone Next.js application in `erp/`.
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
2. Decide whether the Frappe Books tree stays in this repository.
3. Provision a Supabase project and apply Phase 0 migrations only after approval.
4. Start Phase 1: chart of accounts, accounting periods, and double-entry posting.
