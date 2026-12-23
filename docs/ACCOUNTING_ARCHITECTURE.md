# Accounting architecture

Phase 1 adds the accounting core on top of the Phase 0 tenancy model. Journal screens and reports UI are not part of this phase.

## Authority

PostgreSQL is the posting authority. Next.js route handlers authenticate the caller, validate the payload with Zod, and call database functions. The database function checks the session user, company membership, and permission again. Frontend checks are not trusted.

```text
API route
  -> Supabase session (getClaims)
  -> Zod payload validation
  -> database function
       -> lock journal row
       -> validate period, accounts, and balance
       -> post, audit, and return
```

## Posting workflow

1. A draft journal is stored with its lines.
2. `post_journal` locks the draft row.
3. The function rejects a journal that is already posted.
4. Lines must belong to the same company, use active postable accounts, and balance.
5. The journal date must fall in an open fiscal period.
6. A company-scoped number is allocated from `document_sequences`.
7. The journal is marked posted with `posted_by` and `posted_at`.
8. An immutable audit event is written.

Concurrent posts of the same draft serialize on the row lock. The second attempt sees a posted journal and fails.

## Corrections

A posted journal cannot be edited or deleted. `reverse_journal` posts a reversing journal with debit and credit swapped, marks the original reversed, and records `journal_reversals`. A replacement entry is a new journal.

## Calendar

`fiscal_years` run from 1 April to 31 March. `create_fiscal_year` creates twelve monthly `fiscal_periods`. Periods may be open, locked, or closed. Posting is refused unless the period is open.

Phase 0 `accounting_periods` remains in the schema and is not used for posting.

## Ledger

General ledger and trial balance read journal entries and journal lines. Draft and cancelled journals are excluded. Journals with status `posted` or `reversed` are included, because a reversed journal stays in the ledger and its reversing journal offsets it.

## Opening balances

`post_opening_balances` creates one opening-balance journal for a company and fiscal year, validates the lines, and posts it. A second posted opening balance for the same year is rejected.
