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

The submit API returns `liveSubmit: false`.
