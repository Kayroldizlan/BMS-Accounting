# Phase 2 database impact assessment

Phase 2 builds Accounts Receivable on the Phase 1 accounting core. Phase 0 and Phase 1 migration files stay unchanged.

## Existing objects reused

- `companies`, `memberships`, permissions, and `audit_events`
- `chart_of_accounts`, `fiscal_periods`, `journal_entries`, `journal_lines`
- `post_journal_authorized` for atomic journal posting
- `document_sequences` for company-scoped numbers
- `myinvois_outbox`, `myinvois_exchanges`, and `myinvois_documents`

## New objects

Customer master data, payment terms, tax codes, AR account mappings, quotations, sales orders, invoices, credit notes, debit notes, receipts, allocations, refunds, customer opening balances, statements, and aging.

## Accounting core change

A new migration extends `journal_entries.source_type` and adds `source_id`. AR posting creates a draft journal and calls the existing authorized posting function. It does not add a second posting engine.

## Out of scope

No AR screens. No production migration. No live MyInvois submission.
