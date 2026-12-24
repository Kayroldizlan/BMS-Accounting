import { allocateReceiptAction, createReceiptAction, postReceiptAction } from "@/app/actions/ar";
import { ActionForm } from "@/components/workspace/action-form";
import { EmptyState } from "@/components/workspace/empty-state";
import { Field, SelectField } from "@/components/workspace/field";
import { InlineAction } from "@/components/workspace/inline-action";
import { PageHeader } from "@/components/workspace/page-header";
import { RecordTable } from "@/components/workspace/record-table";
import { StatusBadge } from "@/components/workspace/status-badge";
import { t } from "@/lib/i18n/messages";
import { requireWorkspace } from "@/lib/workspace/access";
import { displayMoney, todayIso } from "@/lib/workspace/format";
import { customerOptions } from "@/lib/workspace/lookups";
import { companySelect } from "@/lib/workspace/query";

export default async function ReceiptsPage() {
  const { company, locale } = await requireWorkspace();
  const [receipts, customers, invoices] = await Promise.all([
    companySelect<{ id: string; receipt_number: string | null; receipt_date: string; amount: string; unallocated_amount: string; status: string }>(
      "customer_receipts",
      "id, receipt_number, receipt_date, amount, unallocated_amount, status",
      company.id,
      { column: "receipt_date" },
    ),
    customerOptions(company.id),
    companySelect<{ id: string; invoice_number: string | null }>("sales_invoices", "id, invoice_number", company.id, { column: "invoice_date" }),
  ]);

  return (
    <div className="space-y-6">
      <PageHeader title={t(locale, "receipts")} description="Resit tidak diagih dikreditkan kepada pendahuluan pelanggan." />
      <ActionForm action={createReceiptAction} submitLabel={t(locale, "create")}>
        <SelectField label="Pelanggan" name="customerId" options={customers} required />
        <Field label="Tarikh" name="receiptDate" type="date" defaultValue={todayIso()} required />
        <SelectField label="Kaedah" name="method" options={[{ value: "cash", label: "Tunai" }, { value: "bank", label: "Bank" }]} defaultValue="bank" />
        <Field label="Amaun" name="amount" required />
      </ActionForm>
      <ActionForm action={allocateReceiptAction} submitLabel="Agih">
        <SelectField label="Resit" name="receiptId" options={receipts.map((row) => ({ value: row.id, label: row.receipt_number ?? row.id }))} required />
        <SelectField label="Invois" name="invoiceId" options={invoices.map((row) => ({ value: row.id, label: row.invoice_number ?? row.id }))} required />
        <Field label="Amaun agihan" name="amount" required />
      </ActionForm>
      {receipts.length === 0 ? (
        <EmptyState title={t(locale, "emptyTitle")} body={t(locale, "emptyBody")} />
      ) : (
        <RecordTable
          columns={["Nombor", "Tarikh", "Amaun", "Belum agih", "Status", ""]}
          rows={receipts.map((row) => [
            row.receipt_number ?? "Draf",
            row.receipt_date,
            displayMoney(row.amount),
            displayMoney(row.unallocated_amount),
            <StatusBadge key={row.id} status={row.status} />,
            row.status === "draft" ? <InlineAction key={`${row.id}-p`} action={postReceiptAction} id={row.id} label="Pos" /> : "—",
          ])}
        />
      )}
    </div>
  );
}
