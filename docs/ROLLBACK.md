# Rollback

Use this only after a release has been approved and performed. The current local work has not been deployed.

## Application rollback

1. Stop the new release.
2. Redeploy the previously approved build.
3. Confirm sign-in, the active company, and that demo authentication is still off.
4. Do not reset the database to undo an application release.

## Migration rollback

Posted journals are immutable. Do not delete posted accounting records to undo a release.

1. Stop writes if a migration caused incorrect posting.
2. Restore from the approved backup taken before the migration, or apply a reviewed forward fix.
3. Do not run migration repair, reset, or `db push` unless the project, backup, and approval are explicit.
4. Recheck trial balance, receivables, and payables against posted documents after recovery.

`202612280027_fix_statement_journal_filter` replaces two report functions and changes no accounting rows. Restoring the earlier definitions would bring back the incorrect totals, so prefer a forward fix.

`202612280028_document_corrections` adds tables, functions, triggers, and permissions without changing existing business rows. The current application depends on it, so apply it before deploying this code. An older application build still works against the migrated schema, except that `reverse_journal` now refuses system journals. Once corrections exist, do not drop `document_corrections` or `asset_depreciations`; use a forward fix.

`202612280029_myinvois_profiles` adds one nullable column and two functions. It changes no existing rows.

## MyInvois rollback

Accounting posting and LHDN status stay separate. Rolling back the application does not cancel a document already accepted by LHDN. Cancellation, if still inside the official window, is a separate LHDN action and must not be attempted without credentials and owner approval.
