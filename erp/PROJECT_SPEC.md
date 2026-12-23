# Project specification

## Product

Malaysia Accounting ERP is a standalone accounting system for Malaysian businesses. It is not a module of BMS.

Phase 0 defines the foundation. Later phases add the ledger, source documents, reports, and live MyInvois submission. Those modules must not be built until Phase 0 is reviewed and approved.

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

## Review decision needed

Approve Phase 0 before any accounting module is implemented. Approval also covers whether this repository should keep the existing Frappe Books tree or contain only the standalone ERP.
