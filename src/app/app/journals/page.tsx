import Link from "next/link";

import { Denied } from "@/components/workspace/denied";
import { EmptyState } from "@/components/workspace/empty-state";
import { PageHeader } from "@/components/workspace/page-header";
import { RecordTable } from "@/components/workspace/record-table";
import { StatusBadge } from "@/components/workspace/status-badge";
import { t } from "@/lib/i18n/messages";
import { hasPermission, requireWorkspace } from "@/lib/workspace/access";
import { companySelect } from "@/lib/workspace/query";

export default async function JournalsPage() {
  const { session, company, locale } = await requireWorkspace();
  if (!hasPermission(session, "journal.read")) {
    return <Denied message={t(locale, "permissionDenied")} />;
  }

  const rows = await companySelect<{
    id: string;
    journal_number: string | null;
    journal_date: string;
    description: string;
    status: string;
    source_type: string;
  }>("journal_entries", "id, journal_number, journal_date, description, status, source_type", company.id, {
    column: "journal_date",
  });

  return (
    <div className="space-y-6">
      <PageHeader
        title={t(locale, "journals")}
        description="Jurnal draf tidak menjejaskan lejar. Pos hanya selepas debit sama dengan kredit."
        actionHref={hasPermission(session, "journal.draft") ? "/app/journals/new" : undefined}
        actionLabel={hasPermission(session, "journal.draft") ? t(locale, "create") : undefined}
      />
      {rows.length === 0 ? (
        <EmptyState
          title={t(locale, "emptyTitle")}
          body="Jurnal muncul di sini selepas draf disimpan. Tiada jurnal rekaan dipaparkan."
        />
      ) : (
        <RecordTable
          columns={["Nombor", "Tarikh", "Sumber", "Keterangan", "Status"]}
          rows={rows.map((row) => [
            <Link key={row.id} href={`/app/journals/${row.id}`} className="underline">
              {row.journal_number ?? "Draf"}
            </Link>,
            row.journal_date,
            row.source_type,
            row.description || "—",
            <StatusBadge key={`${row.id}-status`} status={row.status} />,
          ])}
        />
      )}
    </div>
  );
}
