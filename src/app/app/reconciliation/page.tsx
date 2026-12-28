import { addStatementLineAction, matchStatementLineAction, unmatchStatementLineAction } from "@/app/actions/ops";
import { ActionForm } from "@/components/workspace/action-form";
import { EmptyState } from "@/components/workspace/empty-state";
import { Field, SelectField } from "@/components/workspace/field";
import { InlineStateAction } from "@/components/workspace/inline-state-action";
import { PageHeader } from "@/components/workspace/page-header";
import { RecordTable } from "@/components/workspace/record-table";
import { createReadClient } from "@/lib/supabase/read";
import { t } from "@/lib/i18n/messages";
import { hasPermission, requireWorkspace } from "@/lib/workspace/access";
import { displayMoney, todayIso } from "@/lib/workspace/format";
import { cashAccountOptions } from "@/lib/workspace/lookups";
import { companySelect } from "@/lib/workspace/query";

type Candidate = {
  id: string;
  account_id: string;
  description: string | null;
  debit: string;
  credit: string;
  journal_entries: { journal_number: string | null; journal_date: string } | null;
};

export default async function ReconciliationPage() {
  const { session, company, locale } = await requireWorkspace();
  const canWrite = hasPermission(session, "ops.reconcile");
  const supabase = await createReadClient();
  const [lines, accounts] = await Promise.all([
    companySelect<{ id: string; account_id: string; statement_date: string; description: string; amount: string; matched_journal_line_id: string | null }>(
      "bank_statement_lines",
      "id, account_id, statement_date, description, amount, matched_journal_line_id",
      company.id,
      { column: "statement_date" },
    ),
    cashAccountOptions(company.id),
  ]);
  const unmatched = lines.filter((line) => !line.matched_journal_line_id);
  const matched = new Set(lines.map((line) => line.matched_journal_line_id).filter(Boolean));
  const accountIds = [...new Set(unmatched.map((line) => line.account_id))];
  const accountName = new Map(accounts.map((account) => [account.value, account.label]));

  let candidates: Candidate[] = [];
  if (canWrite && accountIds.length > 0) {
    const { data } = await supabase
      .from("journal_lines")
      .select("id, account_id, description, debit, credit, journal_entries!inner(journal_number, journal_date, status)")
      .eq("company_id", company.id)
      .in("account_id", accountIds)
      .eq("journal_entries.status", "posted")
      .order("id")
      .limit(500);
    candidates = ((data ?? []) as unknown as Candidate[])
      .filter((line) => !matched.has(line.id))
      .sort((a, b) => (b.journal_entries?.journal_date ?? "").localeCompare(a.journal_entries?.journal_date ?? ""));
  }

  return (
    <div className="space-y-6">
      <PageHeader title={t(locale, "reconciliation")} description="Padanan tidak mengubah jurnal. Ia hanya menanda baris penyata kepada baris lejar." />
      {canWrite ? (
        <>
          <ActionForm action={addStatementLineAction} submitLabel={t(locale, "save")}>
            <SelectField label="Akaun bank" name="accountId" options={accounts} required />
            <Field label="Tarikh" name="date" type="date" defaultValue={todayIso()} required />
            <Field label="Keterangan" name="description" required />
            <Field label="Amaun" name="amount" required />
          </ActionForm>
          {unmatched.length > 0 ? (
            <ActionForm action={matchStatementLineAction} submitLabel="Padan">
              <SelectField
                label="Baris penyata"
                name="lineId"
                options={unmatched.map((line) => ({ value: line.id, label: `${line.statement_date} · ${line.description} · ${displayMoney(line.amount)}` }))}
                required
              />
              <SelectField
                label="Baris jurnal"
                name="journalLineId"
                options={candidates.map((line) => ({
                  value: line.id,
                  label: `${line.journal_entries?.journal_date ?? ""} · ${line.journal_entries?.journal_number ?? ""} · ${accountName.get(line.account_id) ?? ""} · ${line.description ?? ""} · ${Number(line.debit) > 0 ? `D ${displayMoney(line.debit)}` : `K ${displayMoney(line.credit)}`}`,
                }))}
                required
              />
            </ActionForm>
          ) : null}
        </>
      ) : null}
      {lines.length === 0 ? (
        <EmptyState title={t(locale, "emptyTitle")} body={t(locale, "emptyBody")} />
      ) : (
        <RecordTable
          columns={["Tarikh", "Akaun", "Keterangan", "Amaun", "Padanan", ""]}
          rows={lines.map((line) => [
            line.statement_date,
            accountName.get(line.account_id) ?? "—",
            line.description,
            displayMoney(line.amount),
            line.matched_journal_line_id ? "Dipadan" : "Belum",
            line.matched_journal_line_id && canWrite
              ? <InlineStateAction key={line.id} action={unmatchStatementLineAction} id={line.id} label="Nyahpadan" />
              : "—",
          ])}
        />
      )}
    </div>
  );
}
