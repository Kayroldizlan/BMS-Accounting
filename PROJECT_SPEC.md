# Project specification

## Product

Malaysia Accounting ERP is a standalone accounting system for Malaysian businesses. It operates separately from BMS.

Phase 0 defines the foundation. Phase 1 adds the accounting core: chart of accounts, fiscal periods, journal posting, general ledger, trial balance, opening balances, and period close. Source documents, report screens, and live MyInvois submission remain later phases.

## Business rules already fixed

- Functional currency is Malaysian Ringgit (MYR).
- The financial year runs from 1 April to 31 March.
- The system supports multiple companies, branches, and users.
- Every accounting transaction will use double-entry bookkeeping.
- Total debit must equal total credit before posting.
- Monetary amounts use PostgreSQL `NUMERIC`, never floating point.
- Posted journals will be immutable.
- Corrections will use reversal and adjustment entries.
- Accounting periods can be locked.
- Posting will run inside a database transaction.
- Every transaction will have a unique company-scoped reference.
- Audit history is immutable.
- Reports will derive from posted accounting entries.
- Company isolation is enforced with PostgreSQL row-level security.
- Service-role keys and LHDN secrets stay on the server.

## Phase 0 scope

In scope:

- Requirements inspection and architecture
- Application structure
- Environment configuration
- Design system and responsive shell
- Authentication with Supabase Auth
- Roles, permissions, companies, and branches
- Versioned foundation migrations
- MyInvois client architecture, outbox tables, and validation-status rules
- Automated tests

Out of scope until approval:

- Chart of accounts maintenance
- Journal entry screens and posting
- Sales, purchases, receipts, and payments
- Financial reports
- Live submission of e-Invoices
- Production migration or deployment

## MyInvois

Integration follows the official LHDN MyInvois SDK at https://sdk.myinvois.hasil.gov.my/.

| Environment | Identity and API | Portal |
| --- | --- | --- |
| Sandbox | `https://preprod-api.myinvois.hasil.gov.my` | `https://preprod.myinvois.hasil.gov.my` |
| Production | `https://api.myinvois.hasil.gov.my` | `https://myinvois.hasil.gov.my` |

Supported operations in the server client:

- Login as taxpayer system: `POST /connect/token`
- Validate taxpayer TIN
- Search taxpayer TIN
- Submit documents
- Get submission
- Get document
- Get document details
- Cancel document
- Reject document

Tokens are cached for their lifetime, normally 60 minutes. Sandbox and production credentials are separate. Original requests and responses are stored with secrets redacted. A document is not marked valid until LHDN returns `Valid`.

Accounting posting status and e-Invoice validation status are separate fields.

## Roles

| Role | Purpose |
| --- | --- |
| Owner | Full company control |
| Administrator | Company administration |
| Accountant | Post, reverse, lock periods, submit e-Invoices |
| Bookkeeper | Draft journals and read reports |
| Auditor | Read journals, reports, and audit history |
| Viewer | Read company information and reports |

## Phase 1 accounting core

The accounting core is implemented in the database and server API. It uses `NUMERIC(20,4)`, accrual double-entry posting, and the existing role permissions. Accounting screens are not part of Phase 1.

## Phase 2 accounts receivable

Phase 2 adds customers, quotations, sales orders, sales invoices, credit notes, debit notes, receipts, allocations, refunds, customer statements, AR aging, and a MyInvois queue linked to posted sales documents. Invoice posting uses the Phase 1 journal engine. AR screens and live MyInvois submission are not part of Phase 2.

Phase 2.1 records sales order fulfilment without recognizing revenue, and applies explicit credit-limit rules: `NULL` is no configured limit, `0` is no credit, and a positive amount is the maximum exposure.

Pending approval is not a journal status, because Phase 0 did not include an approval workflow.
