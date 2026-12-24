import { createEquityAction } from "@/app/actions/ops";
import { ActionForm } from "@/components/workspace/action-form";
import { EmptyState } from "@/components/workspace/empty-state";
import { Field, SelectField } from "@/components/workspace/field";
import { PageHeader } from "@/components/workspace/page-header";
import { RecordTable } from "@/components/workspace/record-table";
import { StatusBadge } from "@/components/workspace/status-badge";
import { t } from "@/lib/i18n/messages";
import { requireWorkspace } from "@/lib/workspace/access";
import { displayMoney, todayIso } from "@/lib/workspace/format";
import { companySelect } from "@/lib/workspace/query";

export default async function EquityPage() {
  const { company, locale } = await requireWorkspace();
  const rows = await companySelect<{ id: string; event_number: string | null; event_date: string; event_type: string; amount: string; status: string }>(
    "equity_events",
    "id, event_number, event_date, event_type, amount, status",
    company.id,
    { column: "event_date" },
  );

  return (
    <div className="space-y-6">
      <PageHeader
        title={t(locale, "equity")}
        description="Modal: debit tunai/bank, kredit modal. Ambilan: debit ambilan, kredit tunai/bank. Pinjaman masuk: debit tunai/bank, kredit pinjaman."
      />
      <ActionForm action={createEquityAction} submitLabel={t(locale, "post")}>
        <Field label="Tarikh" name="date" type="date" defaultValue={todayIso()} required />
        <SelectField
          label="Jenis"
          name="eventType"
          options={[
            { value: "capital", label: "Modal" },
            { value: "drawing", label: "Ambilan" },
            { value: "loan_in", label: "Pinjaman masuk" },
            { value: "loan_repay", label: "Bayar pinjaman" },
            { value: "other_income", label: "Pendapatan lain" },
          ]}
        />
        <SelectField label="Kaedah" name="method" options={[{ value: "bank", label: "Bank" }, { value: "cash", label: "Tunai" }]} />
        <Field label="Amaun" name="amount" required />
        <Field label="Keterangan" name="description" required />
      </ActionForm>
      {rows.length === 0 ? (
        <EmptyState title={t(locale, "emptyTitle")} body={t(locale, "emptyBody")} />
      ) : (
        <RecordTable
          columns={["Nombor", "Tarikh", "Jenis", "Amaun", "Status"]}
          rows={rows.map((row) => [row.event_number ?? "Draf", row.event_date, row.event_type, displayMoney(row.amount), <StatusBadge key={row.id} status={row.status} />])}
        />
      )}
    </div>
  );
}
