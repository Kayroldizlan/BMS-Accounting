# MyInvois integration

The integration builds, signs, and submits MyInvois version 1.1 XML for posted sales invoices, credit notes, and debit notes. It has been tested against mocked LHDN responses and the official signed sample. No document has been sent to the LHDN sandbox or production.

## Official contract used

Reviewed against `https://sdk.myinvois.hasil.gov.my` on 2026-12-28 (latest release note dated 25 September 2026).

| Operation | Endpoint |
| --- | --- |
| Login | `POST /connect/token` with `client_credentials` and scope `InvoicingAPI` |
| Submit | `POST /api/v1.0/documentsubmissions/` |
| Submission status | `GET /api/v1.0/documentsubmissions/{submissionUid}` |
| Invalid document details | `GET /api/v1.0/documents/{uuid}/details` |
| Recovery lookup | `GET /api/v1.0/documents/search` |
| Cancel or reject | `PUT /api/v1.0/documents/state/{UUID}/state` |

- Sandbox: `https://preprod-api.myinvois.hasil.gov.my`. Production: `https://api.myinvois.hasil.gov.my`.
- Type codes: `01` invoice, `02` credit note, `03` debit note. Version `1.1`.
- Validation link: `{portal}/{uuid}/share/{longId}`.

## Components

- `src/lib/myinvois/xml.ts` builds minified UBL 2.1 XML in Canonical XML 1.1 form and checks the official field limits and totals.
- `src/lib/myinvois/signature.ts` adds the XAdES signature. Document digest, signature, certificate digest, issuer name, serial number, and signed properties digest reproduce the official `/files/one-doc-signed.xml` sample.
- `src/lib/myinvois/client.ts` calls LHDN with a 30-second timeout, caches tokens per credential, and reads `Retry-After`.
- `src/lib/myinvois/worker.ts` processes queued jobs. `src/lib/myinvois/runtime.ts` connects it to the database.
- `src/lib/myinvois/service.ts` handles user requests from the UI and API.
- `supabase/migrations/202612280030_myinvois_processing.sql` adds the queue, rejection, and worker functions.

`src/lib/myinvois/ar-mapping.ts` keeps the earlier JSON mapping. Live submission uses the XML builder.

## Document content

- Issue date and time are the UTC time at which the worker signs the document, as LHDN requires the current time.
- Line discounts and the share of a document discount are sent as line allowances. Inclusive prices are converted to tax-exclusive prices.
- Tax is grouped by tax type. Each taxed tax code needs a MyInvois tax type (`01` to `05`), set on `/app/settings/myinvois`. Untaxed lines default to `06`. Tax exemption (`E`) is not supported.
- Credit and debit notes reference the original invoice number and its valid LHDN UUID in the same environment.
- Lines without a classification code use the company default. A missing code blocks submission.
- Unit of measure is `C62`. Tourism tax registration is sent as `NA`.
- Documents larger than 300 KB are refused.

## Credentials

- Users with `settings.manage` enter the client ID, client secret, signing certificate (PEM), and unencrypted private key (PEM) on `/app/settings/myinvois`.
- The certificate must be RSA, currently valid, carry the Document Signing usage, and match the company TIN and registration number.
- Values are encrypted with AES-256-GCM using `APP_ENCRYPTION_KEY` and stored in `integration_credentials`, bound to the company, environment, and field. Clients cannot read that table.
- Only the certificate subject and expiry are shown.
- Intermediary login (`onbehalfof`) is not implemented. Each company uses its own ERP credentials.

## Switches

- `MYINVOIS_ENVIRONMENT` selects `sandbox` (default) or `production`.
- `MYINVOIS_LIVE_SUBMIT=true` allows the worker to contact LHDN. It is off by default.
- Production also requires `MYINVOIS_ALLOW_PRODUCTION=true`.
- `APP_ENCRYPTION_KEY` and `SUPABASE_SECRET_KEY` are required to store credentials and run the worker.

## Queue processing

- One submission row exists per company, document, and environment. Queueing an already queued document returns the same row.
- The worker claims one job at a time with a five-minute lease.
- The signed XML is stored in `myinvois_payloads` before it is sent.
- After a timeout, server error, or duplicate response, the worker searches LHDN for the same document number and issue time. A found document is adopted. Otherwise the identical signed bytes are resent. A payload older than 48 hours that LHDN does not have is replaced.
- Transient failures back off exponentially and respect `Retry-After`. After eight failures a submission becomes `failed`.
- Status is polled every 4 seconds, three times per run, and then rescheduled. Document details are read only for invalid documents.
- User actions process a few jobs immediately. A scheduler should call `POST /api/cron/myinvois` with `Authorization: Bearer <CRON_SECRET>` every minute to finish retries and polling.

## Actions

| Action | Permission | Rule |
| --- | --- | --- |
| Submit | `ar.myinvois.submit` | Posted invoice, or posted note whose invoice is valid in MyInvois |
| Check status | `ar.myinvois.submit` | Submitted or valid document |
| Retry | `ar.myinvois.submit` | Failed, invalid, or cancelled document |
| Cancel | `einvoice.cancel` | Valid document within 72 hours of validation, reason up to 300 characters |
| Reject | `einvoice.cancel` | A valid document received by this company, once |

API: `POST /api/ar/myinvois/submit`, `POST /api/ar/myinvois/action`, `POST /api/ar/myinvois/reject`, `GET /api/ar/myinvois/status`.

## Status, errors, and audit

- Accounting posting and MyInvois status are separate. `valid` requires an LHDN UUID and long ID.
- Only the server worker records LHDN results. Signed-in users can no longer call `record_myinvois_result`.
- `ar_myinvois_attempts` and `myinvois_exchanges` are append-only. Exchange logs redact client ID, client secret, bearer tokens, and access tokens, and omit document bodies.
- Requests, status changes, credential updates, and tax type changes write `myinvois.*` audit events.
- A sandbox result does not overwrite an invoice status that has a production submission.

## Profile entry

- Users with `settings.manage` save the company TIN, registration number, SST number, MSIC code, activity, contact, address, and default classification code on `/app/settings/myinvois`. Account mappings must exist first.
- Users with `ar.customer.update` open a customer from `/app/customers` and save the buyer identity and billing address.
- Malaysian addresses use state codes `01` to `16`. Foreign addresses may use `17`.
- A new invoice can carry a three-digit classification code. Lines without one use the company default.

## Limits

- Not yet verified against the LHDN sandbox.
- Refund notes, self-billed documents, consolidated invoices, and tax exemptions are not supported.
- TIN validation against LHDN before submission is not wired to the UI.
- Submissions queued before migration `202612280030` stay idle until a user retries them.

## Inputs still required for sandbox

1. Approval to apply migration `202612280030_myinvois_processing` to `biyzbxehjahrgitpchtx`.
2. `APP_ENCRYPTION_KEY`: 32 random bytes, base64 encoded, kept in the server secret store.
3. `SUPABASE_SECRET_KEY` on the server.
4. `CRON_SECRET` of at least 16 characters and a scheduler calling `/api/cron/myinvois`.
5. A sandbox ERP client ID and client secret from the MyInvois pre-production portal.
6. A signing certificate and private key in PEM form whose subject matches the company TIN and registration number.
7. Complete company and buyer profiles, and a MyInvois tax type for each taxed tax code.
8. Approval to set `MYINVOIS_LIVE_SUBMIT=true` with `MYINVOIS_ENVIRONMENT=sandbox`.
