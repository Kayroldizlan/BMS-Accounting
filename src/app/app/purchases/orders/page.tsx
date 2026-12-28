import { approvePurchaseOrderAction, cancelPurchaseOrderAction, createPurchaseOrderAction, submitPurchaseOrderAction } from "@/app/actions/ap";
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
import { supplierOptions } from "@/lib/workspace/lookups";
import { companySelect } from "@/lib/workspace/query";

export default async function PurchaseOrdersPage() {
  const { session, company, locale } = await requireWorkspace();
  const can = (permission: string) => hasPermission(session, permission);
  const [rows, suppliers] = await Promise.all([
    companySelect<{ id: string; po_number: string | null; order_date: string; status: string; total: string }>(
      "purchase_orders",
      "id, po_number, order_date, status, total",
      company.id,
      { column: "order_date" },
    ),
    supplierOptions(company.id),
  ]);

  return (
    <div className="space-y-6">
      <PageHeader title={t(locale, "purchaseOrders")} description="Pesanan belian tidak mengepos jurnal." />
      <ActionForm action={createPurchaseOrderAction} allowed={can("ap.po.create")} submitLabel={t(locale, "create")}>
        <SelectField label="Pembekal" name="supplierId" options={suppliers} required />
        <Field label="Tarikh" name="orderDate" type="date" defaultValue={todayIso()} required />
        <DocumentLinesEditor mode="quantityPrice" />
      </ActionForm>
      {rows.length === 0 ? (
        <EmptyState title={t(locale, "emptyTitle")} body={t(locale, "emptyBody")} />
      ) : (
        <RecordTable
          columns={["Nombor", "Tarikh", "Jumlah", "Status", ""]}
          rows={rows.map((row) => [
            row.po_number ?? "Draf",
            row.order_date,
            displayMoney(row.total),
            <StatusBadge key={row.id} status={row.status} />,
            <div key={`${row.id}-a`} className="flex gap-2">
              {row.status === "draft" ? <InlineAction action={submitPurchaseOrderAction} allowed={can("ap.po.submit")} id={row.id} label="Hantar" /> : null}
              {row.status === "submitted" || row.status === "pending_approval" ? <InlineAction action={approvePurchaseOrderAction} allowed={can("ap.po.approve")} id={row.id} label="Lulus" /> : null}
              {["draft", "submitted", "pending_approval", "approved"].includes(row.status) ? (
                <ActionForm action={cancelPurchaseOrderAction} allowed={can("ap.po.cancel")} submitLabel="Batal">
                  <input type="hidden" name="id" value={row.id} />
                  <Field label="Sebab" name="reason" required />
                </ActionForm>
              ) : null}
            </div>,
          ])}
        />
      )}
    </div>
  );
}
