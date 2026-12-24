import { notFound } from "next/navigation";

import { cancelJournalAction, postJournalAction, reverseJournalAction } from "@/app/actions/accounting";
import { ActionForm } from "@/components/workspace/action-form";
import { Field } from "@/components/workspace/field";
import { InlineAction } from "@/components/workspace/inline-action";
import { PageHeader } from "@/components/workspace/page-header";
import { RecordTable } from "@/components/workspace/record-table";
import { StatusBadge } from "@/components/workspace/status-badge";
import { createReadClient } from "@/lib/supabase/read";
import { hasPermission, requireWorkspace } from "@/lib/workspace/access";
import { displayMoney, todayIso } from "@/lib/workspace/format";

export default async function JournalDetailPage({ params }: { params: Promise<{ id: string }> }) {
  const { session, company } = await requireWorkspace();
  const { id } = await params;
  const supabase = await createReadClient();
  const { data: journal } = await supabase
    .from("journal_entries")
    .select("id, journal_number, journal_date, description, status, source_type")
    .eq("company_id", company.id)
    .eq("id", id)
    .maybeSingle();
  if (!journal) notFound();

  const { data: lines } = await supabase
    .from("journal_lines")
    .select("id, line_number, description, debit, credit, account_id, chart_of_accounts(code, name)")
    .eq("journal_id", id)
    .order("line_number");

  return (
    <div className="space-y-6">
      <PageHeader
        title={journal.journal_number ?? "Jurnal draf"}
        description={`${journal.journal_date} · ${journal.description || "Tiada keterangan"}`}
      />
      <div className="flex flex-wrap items-center gap-3">
        <StatusBadge status={journal.status} />
        {journal.status === "draft" && hasPermission(session, "journal.post") ? (
          <InlineAction action={postJournalAction} id={journal.id} label="Pos jurnal" />
        ) : null}
        {journal.status === "draft" && hasPermission(session, "journal.draft") ? (
          <InlineAction action={cancelJournalAction} id={journal.id} label="Batal draf" />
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
      {journal.status === "posted" && journal.source_type === "manual" && hasPermission(session, "journal.reverse") ? (
        <ActionForm action={reverseJournalAction} submitLabel="Songsang jurnal">
          <input type="hidden" name="id" value={journal.id} />
          <Field label="Tarikh songsangan" name="reversalDate" type="date" defaultValue={todayIso()} required />
          <Field label="Sebab" name="reason" required />
          <p className="text-sm text-muted-foreground">
            Jurnal yang telah dipos tidak diubah. Songsangan mencipta jurnal baharu yang menterbalikkan debit dan kredit.
          </p>
        </ActionForm>
      ) : null}
    </div>
  );
}
