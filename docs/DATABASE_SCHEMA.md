# Database schema

Phase 0 tables are unchanged. Phase 1 adds the accounting core.

## Reference data

| Table | Purpose |
| --- | --- |
| `account_categories` | Asset, liability, equity, revenue, cost of sales, expense |
| `account_types` | Account types and their normal balance |

## Company books

| Table | Purpose |
| --- | --- |
| `chart_of_accounts` | Company accounts, hierarchy, control and system flags |
| `fiscal_years` | 1 April to 31 March years |
| `fiscal_periods` | Monthly periods with open, locked, and closed status |
| `journal_entries` | Journal headers and posting status |
| `journal_lines` | Debit and credit lines in `NUMERIC(20,4)` |
| `journal_reversals` | Link from a reversed journal to its reversing journal |
| `journal_attachments` | Attachment metadata for a draft journal |

`document_sequences` allocates journal numbers per company.

## Relationships

- A chart account belongs to one company and may have a parent in the same company.
- A fiscal period belongs to one fiscal year and one company.
- A journal belongs to one company and, after posting, to one fiscal period.
- A journal line belongs to one journal and one account in the same company.
- A reversal row points at the original journal and the reversing journal.

## Functions

| Function | Purpose |
| --- | --- |
| `create_fiscal_year` | Create a fiscal year and twelve periods |
| `lock_fiscal_period` / `unlock_fiscal_period` | Lock control |
| `close_fiscal_period` / `reopen_fiscal_period` | Controlled close and reopen |
| `post_journal` | Atomic posting |
| `cancel_draft_journal` | Cancel a draft |
| `reverse_journal` | Reverse a posted journal |
| `post_opening_balances` | Post the opening balance journal |
| `general_ledger` | Ledger movements and running balance |
| `trial_balance` | Opening, period, and closing debit and credit |

## Security

Row-level security limits reads and draft writes to the caller's company permissions. Posted journals have no client update policy. Posting, reversal, period close, and opening balances run only through database functions that re-check permission. Triggers reject mutation of posted journals, cross-company lines, overlapping periods, and deletion of accounts used in posted transactions.
