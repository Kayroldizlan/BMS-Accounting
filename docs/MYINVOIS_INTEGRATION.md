# MyInvois integration

Phase 2 links MyInvois to posted sales invoices, credit notes, and debit notes. It does not submit real documents.

## Official contract used

- Submit endpoint already implemented by the Phase 0 client: `POST /api/v1.0/documentsubmissions/`
- Submission document fields: `format`, `document`, `documentHash`, `codeNumber`
- Invoice type codes: `01` invoice, `02` credit note, `03` debit note
- Document version prepared by the mapper: `1.1`
- Sandbox host: `https://preprod-api.myinvois.hasil.gov.my`
- Production host: `https://api.myinvois.hasil.gov.my`

The mapper follows the Invoice v1.1 field list and the official Invoice 1.1 JSON sample. Credit notes and debit notes include the original invoice number and LHDN UUID when the original invoice is already valid.

## Status rules

- Accounting posting status and MyInvois status are separate.
- Queueing does not mark a document valid.
- `valid` requires an LHDN UUID and long ID.
- A submitted or valid document is not queued again.
- Failed submissions may be queued again.
- Request and response history is stored on `ar_myinvois_attempts` and the existing MyInvois exchange tables.

## Not done in this phase

- Digital signature required by document version 1.1
- Live sandbox or production submission
- Automatic polling worker
- Taxpayer TIN validation against LHDN
- Cancel and reject actions against LHDN
- Retry worker for failed submissions

The submit API returns `liveSubmit: false`.

Official rules used for the gap review:

- Validate taxpayer TIN before relying on it: `GET /api/v1.0/taxpayer/validate/{tin}`
- Submit documents: `POST /api/v1.0/documentsubmissions/`
- Cancel or reject: `PUT /api/v1.0/documents/state/{UUID}/state` within the official window, currently documented as 72 hours from validation
- Version 1.1 documents require a Malaysian digital signature

`/app/settings/myinvois` reports readiness without displaying secrets and without submitting documents.

## Profile entry

- Users with `settings.manage` save the company TIN, registration number, SST number, MSIC code, activity, contact, address, and default classification code on `/app/settings/myinvois`. Account mappings must exist first. `update_myinvois_company_profile` writes `myinvois.company_profile_updated`.
- Users with `ar.customer.update` open a customer from `/app/customers` and save the buyer identity and billing address. `update_myinvois_customer_profile` writes `myinvois.customer_profile_updated`.
- State is stored as the MyInvois code `01` to `17`.
- A new invoice can carry a three-digit classification code. Lines without one use the company default.


## Code review, 2026-12-28

- `MyInvoisClient` is not instantiated by any page or route. `/api/ar/myinvois/submit` prepares an envelope and queues a record only.
- The queued record does not store the prepared document, and nothing processes the queue.
- Client calls time out after 30 seconds, non-JSON responses are recorded, and the token cache is keyed by environment and client id.
- Stored tax fractions are sent as percentages. Credit and debit note lines derive their percentage from the line tax and use the company default classification, or `022` when none is set.
- Only a posted credit note can be queued, and a queued, submitted, or valid credit note cannot be reversed in accounting.
- Issue time is the current UTC time while issue date is the document date, so the pair can be inconsistent.
- Tax type is inferred as `02` for taxed lines and `06` otherwise. The UI does not manage tax codes.
- The readiness page checks the fields the mapper requires. It does not validate TIN values with LHDN.
- No signing certificate, sandbox credential, or production credential is configured.

## Inputs still required

1. `MYINVOIS_SANDBOX_CLIENT_ID` and `MYINVOIS_SANDBOX_CLIENT_SECRET` from the MyInvois sandbox portal, stored on the server.
2. Company TIN, registration number, MSIC code, business activity, phone, address, city, state, and default classification code.
3. Buyer TIN, registration or identity number, phone, and billing address for each customer.
4. A Malaysian digital signing certificate and private key for document version 1.1, and a decision on where it is stored.
5. Approval before any sandbox submission, and separate approval and production credentials before production use.
