# Migration list

Apply these only after Phase 0 approval, and never against production without a separate approval.

| Version | File | Status | Purpose |
| --- | --- | --- | --- |
| 202612230001 | `supabase/migrations/202612230001_phase0_foundation.sql` | Ready for review | Companies, branches, profiles, roles, permissions, audit, periods, sequences, MyInvois outbox and documents |
| 202612230002 | `supabase/migrations/202612230002_phase0_security.sql` | Ready for review | RLS, bootstrap function, immutability triggers, validation guard |
| 202612230003 | `supabase/migrations/202612230003_phase0_storage.sql` | Ready for review, Supabase only | Private `company-documents` bucket and storage policies |

## Planned, not created

| Version | Purpose |
| --- | --- |
| Phase 1 | Chart of accounts, journals, journal lines, posting function, reversal function |
| Phase 1 | Period generation and lock enforcement on posting |
| Phase 1 | Company-scoped reference allocation from `document_sequences` |
| Phase 2 | Customers, suppliers, sales and purchase documents |
| Phase 3 | MyInvois document mapping, signing, and outbox worker writes |
| Phase 4 | Report views over posted journal lines |

Phase 0 already creates `accounting_periods` and `document_sequences` so later posting cannot invent a second calendar or a second numbering scheme. Those tables contain no financial records.
