import { allocateReceiptAction, cancelReceiptAction, createReceiptAction, postReceiptAction, unallocateReceiptAction } from "@/app/actions/ar";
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
import { customerOptions } from "@/lib/workspace/lookups";
import { companySelect } from "@/lib/workspace/query";

function fullyUnallocated(amount: string, unallocated: string) {
  try {
    return parseMoney(String(amount)) === parseMoney(String(unallocated));
  } catch {
    return false;
  }
}

export default async function ReceiptsPage() {
  const { session, company, locale } = await requireWorkspace();
  const can = (permission: string) => hasPermission(session, permission);
  const [receipts, customers, invoices, allocations] = await Promise.all([
    companySelect<{ id: string; receipt_number: string | null; receipt_date: string; amount: string; unallocated_amount: string; status: string }>(
      "customer_receipts",
      "id, receipt_number, receipt_date, amount, unallocated_amount, status",
      company.id,
      { column: "receipt_date" },
    ),
    customerOptions(company.id),
    companySelect<{ id: string; invoice_number: string | null; outstanding_amount: string; status: string }>(
      "sales_invoices",
      "id, invoice_number, outstanding_amount, status",
      company.id,
      { column: "invoice_date" },
      { column: "status", values: ["posted", "partially_paid", "overdue"] },
    ),
    companySelect<{ id: string; receipt_id: string; invoice_id: string | null; amount: string; status: string }>(
      "customer_receipt_allocations",
      "id, receipt_id, invoice_id, amount, status",
      company.id,
      { column: "created_at" },
      { column: "status", values: ["posted"] },
    ),
  ]);
  const receiptLabel = new Map(receipts.map((row) => [row.id, row.receipt_number ?? "Draf"]));
  const invoiceLabel = new Map(invoices.map((row) => [row.id, row.invoice_number ?? row.id]));
  const openReceipts = receipts.filter((row) => {
    if (row.status !== "posted") return false;
    try {
      return parseMoney(String(row.unallocated_amount)) > 0n;
    } catch {
      return false;
    }
  });

  return (
    <div className="space-y-6">
      <PageHeader title={t(locale, "receipts")} description="Resit tidak diagih dikreditkan kepada pendahuluan pelanggan. Batalkan hanya selepas semua agihan dinyahagih." />
      <ActionForm action={createReceiptAction} allowed={can("ar.receipt.create")} submitLabel={t(locale, "create")}>
        <SelectField label="Pelanggan" name="customerId" options={customers} required />
        <Field label="Tarikh" name="receiptDate" type="date" defaultValue={todayIso()} required />
        <SelectField label="Kaedah" name="method" options={[{ value: "cash", label: "Tunai" }, { value: "bank", label: "Bank" }]} defaultValue="bank" />
        <Field label="Amaun" name="amount" required />
      </ActionForm>
      <ActionForm action={allocateReceiptAction} allowed={can("ar.receipt.allocate")} submitLabel="Agih">
        <SelectField
          label="Resit"
          name="receiptId"
          options={openReceipts.map((row) => ({ value: row.id, label: `${row.receipt_number ?? row.id} · ${displayMoney(row.unallocated_amount)}` }))}
          required
        />
        <SelectField
          label="Invois"
          name="invoiceId"
          options={invoices.map((row) => ({ value: row.id, label: `${row.invoice_number ?? row.id} · ${displayMoney(row.outstanding_amount)}` }))}
          required
        />
        <Field label="Amaun agihan" name="amount" id="allocationAmount" required />
      </ActionForm>
      {allocations.length > 0 ? (
        <RecordTable
          columns={["Resit", "Invois", "Amaun", "Status", ""]}
          rows={allocations.map((row) => [
            receiptLabel.get(row.receipt_id) ?? row.receipt_id,
            row.invoice_id ? (invoiceLabel.get(row.invoice_id) ?? row.invoice_id) : "—",
            displayMoney(row.amount),
            <StatusBadge key={row.id} status={row.status} />,
            <ActionForm key={`${row.id}-u`} action={unallocateReceiptAction} allowed={can("ar.receipt.allocate")} submitLabel="Nyahagih">
              <input type="hidden" name="id" value={row.id} />
            </ActionForm>,
          ])}
        />
      ) : null}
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
            row.status === "draft" ? (
              <InlineAction key={`${row.id}-p`} action={postReceiptAction} allowed={can("ar.receipt.post")} id={row.id} label="Pos" />
            ) : row.status === "posted" && fullyUnallocated(row.amount, row.unallocated_amount) ? (
              <ActionForm key={`${row.id}-c`} action={cancelReceiptAction} allowed={can("ar.receipt.post")} submitLabel="Batal">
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
