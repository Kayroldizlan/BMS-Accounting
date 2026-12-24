# Migration list

Apply these only after Phase 0 approval, and never against production without a separate approval.

| Version | File | Status | Purpose |
| --- | --- | --- | --- |
| 202612230001 | `supabase/migrations/202612230001_phase0_foundation.sql` | Ready for review | Companies, branches, profiles, roles, permissions, audit, periods, sequences, MyInvois outbox and documents |
| 202612230002 | `supabase/migrations/202612230002_phase0_security.sql` | Ready for review | RLS, bootstrap function, immutability triggers, validation guard |
| 202612230003 | `supabase/migrations/202612230003_phase0_storage.sql` | Ready for review, Supabase only | Private `company-documents` bucket and storage policies |
| 202612230004 | `supabase/migrations/202612230004_phase1_accounting_schema.sql` | Created, not applied to production | Chart of accounts, fiscal years and periods, journals, reversals, attachments |
| 202612230005 | `supabase/migrations/202612230005_phase1_accounting_guards.sql` | Created, not applied to production | Immutability, overlap, and cross-company guards |
| 202612230006 | `supabase/migrations/202612230006_phase1_accounting_functions.sql` | Created, not applied to production | Posting, reversal, opening balances, period close, ledger, trial balance |
| 202612230007 | `supabase/migrations/202612230007_phase1_accounting_security.sql` | Created, not applied to production | Phase 1 row-level security |
| 202612230008 | `supabase/migrations/202612230008_phase1_hardening.sql` | Created, not applied to production | Permission separation, search path, ledger filters, and period-close order |
| 202612230009 | `supabase/migrations/202612230009_phase2_ar_schema.sql` | Created, not applied to production | AR master data, sales documents, receipts, openings, and MyInvois submission records |
| 202612230010 | `supabase/migrations/202612230010_phase2_ar_functions.sql` | Created, not applied to production | AR calculations, posting, allocation, statements, aging, and MyInvois queue |
| 202612230011 | `supabase/migrations/202612230011_phase2_ar_security.sql` | Created, not applied to production | AR row-level security and posted-document immutability |
| 202612230012 | `supabase/migrations/202612230012_phase2_1_ar_hardening.sql` | Created, not applied to production | Sales order fulfilment records, audited conversion of Phase 2 zero credit limits, and explicit credit-limit semantics |
| 202612230013 | `supabase/migrations/202612230013_phase2_1_remediation.sql` | Created, not applied to production | Fulfilment idempotency conflict checks and credit-position reporting |
| 202612230014 | `supabase/migrations/202612230014_phase2_1_final_hardening.sql` | Created, not applied to production | Reversed fulfilment retry rejection, reversal ownership checks, and credit-limit audit events |
| 202612230015 | `supabase/migrations/202612230015_phase3_ap_schema.sql` | Merged to develop, not applied to production | Supplier, purchasing, bill, payment, and opening-balance tables |
| 202612230016 | `supabase/migrations/202612230016_phase3_ap_functions.sql` | Merged to develop, not applied to production | AP posting, allocation, opening balances, statements, and aging |
| 202612230017 | `supabase/migrations/202612230017_phase3_ap_security.sql` | Merged to develop, not applied to production | AP row-level security, immutability, and payment reversal |
| 202612230018 | `supabase/migrations/202612230018_phase3_ap_remediation_schema.sql` | Merged to develop, not applied to production | Adjustment tax columns, credit allocations, and requisition conversion records |
| 202612230019 | `supabase/migrations/202612230019_phase3_ap_remediation_functions.sql` | Merged to develop, not applied to production | Taxed adjustments, PO bill ownership, credit aging, reversals, and requisition conversion |
| 202612230020 | `supabase/migrations/202612230020_phase3_ap_remediation_security.sql` | Merged to develop, not applied to production | Remediation grants, RLS, and posted-adjustment immutability |
| 202612230021 | `supabase/migrations/202612230021_phase3_ap_reporting.sql` | Merged to develop, not applied to production | Multi-currency supplier statements, AP aging carrying amounts, and AP reconciliation |
| 202612230022 | `supabase/migrations/202612230022_phase3_1_ap_hardening.sql` | Created, not applied to production | AP reversal effective dates and historical as-of reporting |
| 202612230023 | `supabase/migrations/202612230023_operations_schema.sql` | Created, not applied to production | Inventory, cash operations, assets, equity, and extra journal source types |
| 202612230024 | `supabase/migrations/202612230024_operations_functions.sql` | Created, not applied to production | Default chart bootstrap, operations posting, P&L, balance sheet, and cash flow |
| 202612230025 | `supabase/migrations/202612230025_operations_security.sql` | Created, not applied to production | Operations row-level security and function grants |

Migration `202612230014` is forward-only. A rollback would restore the previous function definitions in a later migration. Reversed fulfilments and their idempotency keys are retained.

Functions that call `digest` in `202612230013`, `202612230014`, `202612230016`, and `202612230019` set `search_path` to `public, extensions, pg_temp`. `public` stays first so the call still resolves when `pgcrypto` is installed in `public`. `extensions` follows so the same unqualified `digest` call resolves when hosted Supabase installs `pgcrypto` there. These migrations do not call `extensions.digest` directly.

On hosted project `biyzbxehjahrgitpchtx`, `supabase_migrations.schema_migrations` records the names of `202612230001` through `202612230012`, but the stored versions are apply timestamps rather than those filename prefixes. The CLI matches migration history by version. Until that history is reconciled, `supabase db push` can treat the local files as unapplied. This note does not change the remote ledger.

## Planned, not created

| Version | Purpose |
| --- | --- |
| Phase 3 | Merged to develop in `202612230015` to `202612230021`, not applied to production |
| Phase 4 | Inventory schema and posting created in `202612230023` to `202612230025`, not applied to production |
| Phase 5 | MyInvois signing, live submission, and later report views |

Phase 0 created `accounting_periods` and `document_sequences`. Phase 1 posting uses `fiscal_years` and `fiscal_periods`, and journal numbers come from `document_sequences`. `accounting_periods` is retained and is not used for posting. None of these migrations have been applied to production.
