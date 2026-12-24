import { addStatementLineAction, matchStatementLineAction } from "@/app/actions/ops";
import { ActionForm } from "@/components/workspace/action-form";
import { EmptyState } from "@/components/workspace/empty-state";
import { Field, SelectField } from "@/components/workspace/field";
import { PageHeader } from "@/components/workspace/page-header";
import { RecordTable } from "@/components/workspace/record-table";
import { createReadClient } from "@/lib/supabase/read";
import { t } from "@/lib/i18n/messages";
import { requireWorkspace } from "@/lib/workspace/access";
import { displayMoney, todayIso } from "@/lib/workspace/format";
import { accountOptions } from "@/lib/workspace/lookups";
import { companySelect } from "@/lib/workspace/query";

export default async function ReconciliationPage() {
  const { company, locale } = await requireWorkspace();
  const supabase = await createReadClient();
  const [lines, accounts] = await Promise.all([
    companySelect<{ id: string; statement_date: string; description: string; amount: string; matched_journal_line_id: string | null }>(
      "bank_statement_lines",
      "id, statement_date, description, amount, matched_journal_line_id",
      company.id,
      { column: "statement_date" },
    ),
    accountOptions(company.id, ["bank", "current_asset"]),
  ]);
  const { data: journalLines } = await supabase
    .from("journal_lines")
    .select("id, description, debit, credit")
    .eq("company_id", company.id)
    .limit(50);

  return (
    <div className="space-y-6">
      <PageHeader title={t(locale, "reconciliation")} description="Padanan tidak mengubah jurnal. Ia hanya menanda baris penyata kepada baris lejar." />
      <ActionForm action={addStatementLineAction} submitLabel={t(locale, "save")}>
        <SelectField label="Akaun bank" name="accountId" options={accounts} required />
        <Field label="Tarikh" name="date" type="date" defaultValue={todayIso()} required />
        <Field label="Keterangan" name="description" required />
        <Field label="Amaun" name="amount" required />
      </ActionForm>
      <ActionForm action={matchStatementLineAction} submitLabel="Padan">
        <SelectField label="Baris penyata" name="lineId" options={lines.map((line) => ({ value: line.id, label: `${line.statement_date} · ${line.description}` }))} required />
        <SelectField
          label="Baris jurnal"
          name="journalLineId"
          options={(journalLines ?? []).map((line) => ({ value: line.id, label: `${line.description} · ${line.debit}/${line.credit}` }))}
          required
        />
      </ActionForm>
      {lines.length === 0 ? (
        <EmptyState title={t(locale, "emptyTitle")} body={t(locale, "emptyBody")} />
      ) : (
        <RecordTable
          columns={["Tarikh", "Keterangan", "Amaun", "Padanan"]}
          rows={lines.map((line) => [line.statement_date, line.description, displayMoney(line.amount), line.matched_journal_line_id ? "Dipadan" : "Belum"])}
        />
      )}
    </div>
  );
}
