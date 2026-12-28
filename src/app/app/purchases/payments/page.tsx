import { allocatePaymentAction, createPaymentAction, postPaymentAction, reversePaymentAction } from "@/app/actions/ap";
import { ActionForm } from "@/components/workspace/action-form";
import { EmptyState } from "@/components/workspace/empty-state";
import { Field, SelectField } from "@/components/workspace/field";
import { InlineAction } from "@/components/workspace/inline-action";
import { PageHeader } from "@/components/workspace/page-header";
import { RecordTable } from "@/components/workspace/record-table";
import { StatusBadge } from "@/components/workspace/status-badge";
import { parseMoney } from "@/lib/accounting/money";
import { t } from "@/lib/i18n/messages";
import { hasPermission, requireWorkspace } from "@/lib/workspace/access";
import { displayMoney, todayIso } from "@/lib/workspace/format";
import { supplierOptions } from "@/lib/workspace/lookups";
import { companySelect } from "@/lib/workspace/query";

export default async function PaymentsPage() {
  const { session, company, locale } = await requireWorkspace();
  const can = (permission: string) => hasPermission(session, permission);
  const [rows, suppliers, bills] = await Promise.all([
    companySelect<{ id: string; payment_number: string | null; payment_date: string; amount: string; unallocated_amount: string; status: string }>(
      "supplier_payments",
      "id, payment_number, payment_date, amount, unallocated_amount, status",
      company.id,
      { column: "payment_date" },
    ),
    supplierOptions(company.id),
    companySelect<{ id: string; bill_number: string | null; outstanding_amount: string; status: string }>(
      "supplier_bills",
      "id, bill_number, outstanding_amount, status",
      company.id,
      { column: "created_at" },
      { column: "status", values: ["posted", "partially_paid", "overdue"] },
    ),
  ]);
  const openPayments = rows.filter((row) => {
    if (row.status !== "posted") return false;
    try {
      return parseMoney(String(row.unallocated_amount)) > 0n;
    } catch {
      return false;
    }
  });

  return (
    <div className="space-y-6">
      <PageHeader title={t(locale, "payments")} description="Bayaran dipos ke pendahuluan pembekal, kemudian diagihkan kepada bil." />
      <ActionForm action={createPaymentAction} allowed={can("ap.payment.create")} submitLabel={t(locale, "create")}>
        <SelectField label="Pembekal" name="supplierId" options={suppliers} required />
        <Field label="Tarikh" name="paymentDate" type="date" defaultValue={todayIso()} required />
        <SelectField label="Kaedah" name="method" options={[{ value: "bank_transfer", label: "Bank" }, { value: "cash", label: "Tunai" }]} />
        <Field label="Amaun" name="amount" required />
      </ActionForm>
      <ActionForm action={allocatePaymentAction} allowed={can("ap.payment.allocate")} submitLabel="Agih">
        <SelectField
          label="Bayaran"
          name="paymentId"
          options={openPayments.map((row) => ({ value: row.id, label: `${row.payment_number ?? row.id} · ${displayMoney(row.unallocated_amount)}` }))}
          required
        />
        <SelectField
          label="Bil"
          name="billId"
          options={bills.map((row) => ({ value: row.id, label: `${row.bill_number ?? row.id} · ${displayMoney(row.outstanding_amount)}` }))}
          required
        />
        <Field label="Amaun agihan" name="amount" id="allocationAmount" required />
      </ActionForm>
      {rows.length === 0 ? (
        <EmptyState title={t(locale, "emptyTitle")} body={t(locale, "emptyBody")} />
      ) : (
        <RecordTable
          columns={["Nombor", "Tarikh", "Amaun", "Belum agih", "Status", ""]}
          rows={rows.map((row) => [
            row.payment_number ?? "Draf",
            row.payment_date,
            displayMoney(row.amount),
            displayMoney(row.unallocated_amount),
            <StatusBadge key={row.id} status={row.status} />,
            row.status === "draft" || row.status === "approved" ? <InlineAction key={`${row.id}-p`} action={postPaymentAction} allowed={can("ap.payment.post")} id={row.id} label="Pos" /> : row.status === "posted" ? (
              <ActionForm key={`${row.id}-r`} action={reversePaymentAction} allowed={can("ap.payment.reverse")} submitLabel="Songsang">
                <input type="hidden" name="id" value={row.id} />
                <Field label="Sebab" name="reason" required />
              </ActionForm>
            ) : "—",
          ])}
        />
      )}
    </div>
  );
}
