import { createBillAction, postBillAction, reverseBillAction } from "@/app/actions/ap";
import { ActionForm } from "@/components/workspace/action-form";
import { EmptyState } from "@/components/workspace/empty-state";
import { DocumentLinesEditor } from "@/components/workspace/document-lines-editor";
import { Field, SelectField } from "@/components/workspace/field";
import { InlineAction } from "@/components/workspace/inline-action";
import { PageHeader } from "@/components/workspace/page-header";
import { RecordTable } from "@/components/workspace/record-table";
import { StatusBadge } from "@/components/workspace/status-badge";
import { t } from "@/lib/i18n/messages";
import { hasPermission, requireWorkspace } from "@/lib/workspace/access";
import { displayMoney, todayIso } from "@/lib/workspace/format";
import { accountOptions, supplierOptions } from "@/lib/workspace/lookups";
import { companySelect } from "@/lib/workspace/query";

export default async function BillsPage() {
  const { session, company, locale } = await requireWorkspace();
  const can = (permission: string) => hasPermission(session, permission);
  const [rows, suppliers, accounts] = await Promise.all([
    companySelect<{ id: string; bill_number: string | null; supplier_invoice_number: string; supplier_invoice_date: string; status: string; total: string }>(
      "supplier_bills",
      "id, bill_number, supplier_invoice_number, supplier_invoice_date, status, total",
      company.id,
      { column: "supplier_invoice_date" },
    ),
    supplierOptions(company.id),
    accountOptions(company.id, ["operating_expense", "cost_of_sales", "current_asset", "non_current_asset"]),
  ]);

  return (
    <div className="space-y-6">
      <PageHeader title={t(locale, "bills")} description="Pos bil mendebit belanja atau aset dan mengkredit pemiutang." />
      <ActionForm action={createBillAction} allowed={can("ap.bill.create")} submitLabel={t(locale, "create")}>
        <SelectField label="Pembekal" name="supplierId" options={suppliers} required />
        <Field label="No. invois pembekal" name="supplierInvoiceNumber" required />
        <Field label="Tarikh" name="invoiceDate" type="date" defaultValue={todayIso()} required />
        <DocumentLinesEditor mode="quantityPrice" accounts={accounts} />
      </ActionForm>
      {rows.length === 0 ? (
        <EmptyState title={t(locale, "emptyTitle")} body={t(locale, "emptyBody")} />
      ) : (
        <RecordTable
          columns={["Nombor", "Invois", "Tarikh", "Jumlah", "Status", ""]}
          rows={rows.map((row) => [
            row.bill_number ?? "Draf",
            row.supplier_invoice_number,
            row.supplier_invoice_date,
            displayMoney(row.total),
            <StatusBadge key={row.id} status={row.status} />,
            row.status === "draft" || row.status === "approved" ? <InlineAction key={`${row.id}-p`} action={postBillAction} allowed={can("ap.bill.post")} id={row.id} label="Pos" /> : row.status === "posted" || row.status === "partially_paid" || row.status === "paid" ? (
              <ActionForm key={`${row.id}-r`} action={reverseBillAction} allowed={can("ap.bill.reverse")} submitLabel="Songsang">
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
