import { createTransferAction } from "@/app/actions/ops";
import { ActionForm } from "@/components/workspace/action-form";
import { CorrectionPanel } from "@/components/workspace/correction-panel";
import { EmptyState } from "@/components/workspace/empty-state";
import { Field, SelectField } from "@/components/workspace/field";
import { PageHeader } from "@/components/workspace/page-header";
import { RecordTable } from "@/components/workspace/record-table";
import { StatusBadge } from "@/components/workspace/status-badge";
import { t } from "@/lib/i18n/messages";
import { hasPermission, requireWorkspace } from "@/lib/workspace/access";
import { displayMoney, todayIso } from "@/lib/workspace/format";
import { cashAccountOptions } from "@/lib/workspace/lookups";
import { companySelect } from "@/lib/workspace/query";

export default async function TransfersPage() {
  const { session, company, locale } = await requireWorkspace();
  const canWrite = hasPermission(session, "ops.transfer.post");
  const [rows, accounts] = await Promise.all([
    companySelect<{ id: string; transfer_number: string | null; transfer_date: string; amount: string; status: string }>(
      "cash_transfers",
      "id, transfer_number, transfer_date, amount, status",
      company.id,
      { column: "transfer_date" },
    ),
    cashAccountOptions(company.id),
  ]);

  return (
    <div className="space-y-6">
      <PageHeader title={t(locale, "transfers")} description="Pindahan mendebit akaun destinasi dan mengkredit akaun sumber." />
      {canWrite ? (
        <>
          <ActionForm action={createTransferAction} submitLabel={t(locale, "post")}>
            <Field label="Tarikh" name="date" type="date" defaultValue={todayIso()} required />
            <SelectField label="Dari" name="fromAccountId" options={accounts} required />
            <SelectField label="Ke" name="toAccountId" options={accounts} required />
            <Field label="Amaun" name="amount" required />
            <Field label="Keterangan" name="description" defaultValue="Pindahan tunai/bank" />
          </ActionForm>
        </>
      ) : null}
      {rows.length === 0 ? (
        <EmptyState title={t(locale, "emptyTitle")} body={t(locale, "emptyBody")} />
      ) : (
        <RecordTable
          columns={["Nombor", "Tarikh", "Amaun", "Status"]}
          rows={rows.map((row) => [row.transfer_number ?? "Draf", row.transfer_date, displayMoney(row.amount), <StatusBadge key={row.id} status={row.status} />])}
        />
      )}
      <CorrectionPanel session={session} companyId={company.id} records={rows.map((row) => ({ type: "cash_transfer", id: row.id, status: row.status, label: `${row.transfer_number ?? "Draf"} · ${row.transfer_date} · ${displayMoney(row.amount)}` }))} />
    </div>
  );
}
