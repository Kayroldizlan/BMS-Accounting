import Link from "next/link";
import { notFound } from "next/navigation";

import { cancelJournalAction, postJournalAction, reverseJournalAction } from "@/app/actions/accounting";
import { ActionForm } from "@/components/workspace/action-form";
import { Field } from "@/components/workspace/field";
import { PageHeader } from "@/components/workspace/page-header";
import { RecordTable } from "@/components/workspace/record-table";
import { StatusBadge } from "@/components/workspace/status-badge";
import { canReverseJournalSource, journalSourcePath } from "@/lib/accounting/corrections";
import { createReadClient } from "@/lib/supabase/read";
import { hasPermission, requireWorkspace } from "@/lib/workspace/access";
import { displayMoney, todayIso } from "@/lib/workspace/format";

export default async function JournalDetailPage({ params }: { params: Promise<{ id: string }> }) {
  const { session, company } = await requireWorkspace();
  const { id } = await params;
  const supabase = await createReadClient();
  const { data: journal } = await supabase
    .from("journal_entries")
    .select("id, journal_number, journal_date, description, status, source_type, reversal_of_id")
    .eq("company_id", company.id)
    .eq("id", id)
    .maybeSingle();
  if (!journal) notFound();

  const { data: lines } = await supabase
    .from("journal_lines")
    .select("id, line_number, description, debit, credit, account_id, chart_of_accounts(code, name)")
    .eq("journal_id", id)
    .order("line_number");

  const { data: reversal } = journal.status === "reversed"
    ? await supabase
        .from("journal_entries")
        .select("id, journal_number")
        .eq("company_id", company.id)
        .eq("reversal_of_id", journal.id)
        .eq("status", "posted")
        .maybeSingle()
    : { data: null };
  const sourcePath = journalSourcePath(journal.source_type);

  return (
    <div className="space-y-6">
      <PageHeader
        title={journal.journal_number ?? "Jurnal draf"}
        description={`${journal.journal_date} · ${journal.description || "Tiada keterangan"}`}
      />
      <div className="flex flex-wrap items-center gap-3">
        <StatusBadge status={journal.status} />
        {journal.reversal_of_id ? (
          <Link href={`/app/journals/${journal.reversal_of_id}`} className="text-sm underline">Jurnal asal</Link>
        ) : null}
        {reversal ? (
          <Link href={`/app/journals/${reversal.id}`} className="text-sm underline">
            Jurnal songsangan {reversal.journal_number}
          </Link>
        ) : null}
        {journal.status === "draft" && hasPermission(session, "journal.post") ? (
          <ActionForm action={postJournalAction} submitLabel="Pos jurnal">
            <input type="hidden" name="id" value={journal.id} />
          </ActionForm>
        ) : null}
        {journal.status === "draft" && hasPermission(session, "journal.draft") ? (
          <ActionForm action={cancelJournalAction} submitLabel="Batal draf">
            <input type="hidden" name="id" value={journal.id} />
          </ActionForm>
        ) : null}
      </div>
      <RecordTable
        columns={["Baris", "Akaun", "Keterangan", "Debit", "Kredit"]}
        rows={(lines ?? []).map((line) => {
          const account = line.chart_of_accounts as { code?: string; name?: string } | null;
          return [
            String(line.line_number),
            account ? `${account.code} · ${account.name}` : line.account_id,
            line.description || "—",
            displayMoney(line.debit),
            displayMoney(line.credit),
          ];
        })}
      />
      {journal.status === "posted" && canReverseJournalSource(journal.source_type) && hasPermission(session, "journal.reverse") ? (
        <ActionForm action={reverseJournalAction} submitLabel="Songsang jurnal">
          <input type="hidden" name="id" value={journal.id} />
          <Field label="Tarikh songsangan" name="reversalDate" type="date" defaultValue={todayIso()} required />
          <Field label="Sebab" name="reason" required />
          <p className="text-sm text-muted-foreground">
            Jurnal yang telah dipos tidak diubah. Songsangan mencipta jurnal baharu yang menterbalikkan debit dan kredit.
          </p>
        </ActionForm>
      ) : null}
      {journal.status === "posted" && sourcePath ? (
        <p className="text-sm text-muted-foreground">
          Jurnal ini dijana oleh dokumen sumber.{" "}
          <Link href={sourcePath} className="underline">Buka dokumen sumber</Link> untuk melihat atau membetulkannya.
        </p>
      ) : null}
    </div>
  );
}
