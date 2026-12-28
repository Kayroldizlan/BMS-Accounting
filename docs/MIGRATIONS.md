# Migration list

Never apply migrations against production without a separate approval.

| Version | File | Status | Purpose |
| --- | --- | --- | --- |
| 202612230001 | `supabase/migrations/202612230001_phase0_foundation.sql` | Applied to `biyzbxehjahrgitpchtx` | Companies, branches, profiles, roles, permissions, audit, periods, sequences, MyInvois outbox and documents |
| 202612230002 | `supabase/migrations/202612230002_phase0_security.sql` | Applied to `biyzbxehjahrgitpchtx` | RLS, bootstrap function, immutability triggers, validation guard |
| 202612230003 | `supabase/migrations/202612230003_phase0_storage.sql` | Applied to `biyzbxehjahrgitpchtx` | Private `company-documents` bucket and storage policies |
| 202612230004 | `supabase/migrations/202612230004_phase1_accounting_schema.sql` | Applied to `biyzbxehjahrgitpchtx` | Chart of accounts, fiscal years and periods, journals, reversals, attachments |
| 202612230005 | `supabase/migrations/202612230005_phase1_accounting_guards.sql` | Applied to `biyzbxehjahrgitpchtx` | Immutability, overlap, and cross-company guards |
| 202612230006 | `supabase/migrations/202612230006_phase1_accounting_functions.sql` | Applied to `biyzbxehjahrgitpchtx` | Posting, reversal, opening balances, period close, ledger, trial balance |
| 202612230007 | `supabase/migrations/202612230007_phase1_accounting_security.sql` | Applied to `biyzbxehjahrgitpchtx` | Phase 1 row-level security |
| 202612230008 | `supabase/migrations/202612230008_phase1_hardening.sql` | Applied to `biyzbxehjahrgitpchtx` | Permission separation, search path, ledger filters, and period-close order |
| 202612230009 | `supabase/migrations/202612230009_phase2_ar_schema.sql` | Applied to `biyzbxehjahrgitpchtx` | AR master data, sales documents, receipts, openings, and MyInvois submission records |
| 202612230010 | `supabase/migrations/202612230010_phase2_ar_functions.sql` | Applied to `biyzbxehjahrgitpchtx` | AR calculations, posting, allocation, statements, aging, and MyInvois queue |
| 202612230011 | `supabase/migrations/202612230011_phase2_ar_security.sql` | Applied to `biyzbxehjahrgitpchtx` | AR row-level security and posted-document immutability |
| 202612230012 | `supabase/migrations/202612230012_phase2_1_ar_hardening.sql` | Applied to `biyzbxehjahrgitpchtx` | Sales order fulfilment records, audited conversion of Phase 2 zero credit limits, and explicit credit-limit semantics |
| 202612230013 | `supabase/migrations/202612230013_phase2_1_remediation.sql` | Applied to `biyzbxehjahrgitpchtx` | Fulfilment idempotency conflict checks and credit-position reporting |
| 202612230014 | `supabase/migrations/202612230014_phase2_1_final_hardening.sql` | Applied to `biyzbxehjahrgitpchtx` | Reversed fulfilment retry rejection, reversal ownership checks, and credit-limit audit events |
| 202612230015 | `supabase/migrations/202612230015_phase3_ap_schema.sql` | Applied to `biyzbxehjahrgitpchtx` | Supplier, purchasing, bill, payment, and opening-balance tables |
| 202612230016 | `supabase/migrations/202612230016_phase3_ap_functions.sql` | Applied to `biyzbxehjahrgitpchtx` | AP posting, allocation, opening balances, statements, and aging |
| 202612230017 | `supabase/migrations/202612230017_phase3_ap_security.sql` | Applied to `biyzbxehjahrgitpchtx` | AP row-level security, immutability, and payment reversal |
| 202612230018 | `supabase/migrations/202612230018_phase3_ap_remediation_schema.sql` | Applied to `biyzbxehjahrgitpchtx` | Adjustment tax columns, credit allocations, and requisition conversion records |
| 202612230019 | `supabase/migrations/202612230019_phase3_ap_remediation_functions.sql` | Applied to `biyzbxehjahrgitpchtx` | Taxed adjustments, PO bill ownership, credit aging, reversals, and requisition conversion |
| 202612230020 | `supabase/migrations/202612230020_phase3_ap_remediation_security.sql` | Applied to `biyzbxehjahrgitpchtx` | Remediation grants, RLS, and posted-adjustment immutability |
| 202612230021 | `supabase/migrations/202612230021_phase3_ap_reporting.sql` | Applied to `biyzbxehjahrgitpchtx` | Multi-currency supplier statements, AP aging carrying amounts, and AP reconciliation |
| 202612230022 | `supabase/migrations/202612230022_phase3_1_ap_hardening.sql` | Applied to `biyzbxehjahrgitpchtx` | AP reversal effective dates and historical as-of reporting |
| 202612230023 | `supabase/migrations/202612230023_operations_schema.sql` | Applied to `biyzbxehjahrgitpchtx` | Inventory, cash operations, assets, equity, and extra journal source types |
| 202612230024 | `supabase/migrations/202612230024_operations_functions.sql` | Applied to `biyzbxehjahrgitpchtx` | Default chart bootstrap, operations posting, P&L, balance sheet, and cash flow |
| 202612230025 | `supabase/migrations/202612230025_operations_security.sql` | Applied to `biyzbxehjahrgitpchtx` | Operations row-level security and function grants |
| 202612230026 | `supabase/migrations/202612230026_lock_public_schema_migrations.sql` | Applied to `biyzbxehjahrgitpchtx` | Closes client access to `public.schema_migrations` |
| 202612280027 | `supabase/migrations/202612280027_fix_statement_journal_filter.sql` | Applied to `biyzbxehjahrgitpchtx` | `profit_and_loss` and `balance_sheet` count only posted and reversed journals in range |
| 202612280028 | `supabase/migrations/202612280028_document_corrections.sql` | Applied to `biyzbxehjahrgitpchtx` | Cancellation and reversal for credit notes and operations documents, depreciation records, atomic posting, bank unmatching, and permission hardening |
| 202612280029 | `supabase/migrations/202612280029_myinvois_profiles.sql` | Applied to `biyzbxehjahrgitpchtx` | Audited company and customer MyInvois profile updates and a default classification code |
| 202612280030 | `supabase/migrations/202612280030_myinvois_processing.sql` | Local only, not applied | MyInvois queue processing, encrypted signing material, rejections, and worker-only result recording |

All migrations from `202612230001` through `202612280029` have been applied to hosted project `biyzbxehjahrgitpchtx`. The report pages build P&L and the balance sheet from `general_ledger`, which counts posted and reversed journals. `202612280028` and `202612280029` changed no existing business rows.

`202612280030` is pending approval. It adds columns, two tables, and functions, replaces `queue_myinvois_submission`, and revokes `record_myinvois_result` from signed-in users. It changes no existing rows.

Migration `202612230014` is forward-only. A rollback would restore the previous function definitions in a later migration. Reversed fulfilments and their idempotency keys are retained.

Functions that call `digest` in `202612230013`, `202612230014`, `202612230016`, and `202612230019` set `search_path` to `public, extensions, pg_temp`. `public` stays first so the call still resolves when `pgcrypto` is installed in `public`. `extensions` follows so the same unqualified `digest` call resolves when hosted Supabase installs `pgcrypto` there. These migrations do not call `extensions.digest` directly.

On hosted project `biyzbxehjahrgitpchtx`, `supabase_migrations.schema_migrations` matches every local filename prefix through `202612280029`. Check with `supabase migration list --remote=biyzbxehjahrgitpchtx` and preview with `supabase db push --remote=biyzbxehjahrgitpchtx --skip-vault --dry-run`.

## Later phases

| Version | Purpose |
| --- | --- |
| Phase 3 | `202612230015` to `202612230022` |
| Phase 4 | Inventory and operations in `202612230023` to `202612230025`, corrections in `202612280028` |
| Phase 5 | MyInvois processing in `202612280030` and later report views |

Phase 0 created `accounting_periods` and `document_sequences`. Phase 1 posting uses `fiscal_years` and `fiscal_periods`, and journal numbers come from `document_sequences`. `accounting_periods` is retained and is not used for posting. The application itself has not been deployed.
