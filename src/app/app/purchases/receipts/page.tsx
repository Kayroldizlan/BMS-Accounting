import { createGoodsReceiptAction, postGoodsReceiptAction } from "@/app/actions/ap";
import { ActionForm } from "@/components/workspace/action-form";
import { EmptyState } from "@/components/workspace/empty-state";
import { Field, SelectField } from "@/components/workspace/field";
import { InlineAction } from "@/components/workspace/inline-action";
import { PageHeader } from "@/components/workspace/page-header";
import { RecordTable } from "@/components/workspace/record-table";
import { StatusBadge } from "@/components/workspace/status-badge";
import { createClient } from "@/lib/supabase/server";
import { t } from "@/lib/i18n/messages";
import { requireWorkspace } from "@/lib/workspace/access";
import { todayIso } from "@/lib/workspace/format";
import { companySelect } from "@/lib/workspace/query";

export default async function GoodsReceiptsPage() {
  const { company, locale } = await requireWorkspace();
  const supabase = await createClient();
  const [rows, orders] = await Promise.all([
    companySelect<{ id: string; grn_number: string | null; receipt_date: string; status: string }>(
      "goods_received_notes",
      "id, grn_number, receipt_date, status",
      company.id,
      { column: "receipt_date" },
    ),
    companySelect<{ id: string; po_number: string | null }>("purchase_orders", "id, po_number", company.id, { column: "order_date" }),
  ]);
  const { data: lines } = await supabase
    .from("purchase_order_lines")
    .select("id, description, purchase_order_id")
    .eq("company_id", company.id);

  return (
    <div className="space-y-6">
      <PageHeader title={t(locale, "goodsReceipts")} description="Pos GRN mengemas kini kuantiti diterima. Tiada jurnal GRNI dalam fasa ini." />
      <ActionForm action={createGoodsReceiptAction} submitLabel={t(locale, "create")}>
        <SelectField label="Pesanan belian" name="purchaseOrderId" options={orders.map((row) => ({ value: row.id, label: row.po_number ?? row.id }))} required />
        <SelectField label="Baris pesanan" name="purchaseOrderLineId" options={(lines ?? []).map((line) => ({ value: line.id, label: line.description }))} required />
        <Field label="Tarikh" name="receiptDate" type="date" defaultValue={todayIso()} required />
        <Field label="Kuantiti" name="quantity" defaultValue="1" required />
        <Field label="Rujukan DO" name="deliveryOrderReference" />
      </ActionForm>
      {rows.length === 0 ? (
        <EmptyState title={t(locale, "emptyTitle")} body={t(locale, "emptyBody")} />
      ) : (
        <RecordTable
          columns={["Nombor", "Tarikh", "Status", ""]}
          rows={rows.map((row) => [
            row.grn_number ?? "Draf",
            row.receipt_date,
            <StatusBadge key={row.id} status={row.status} />,
            row.status === "draft" ? <InlineAction key={`${row.id}-p`} action={postGoodsReceiptAction} id={row.id} label="Pos" /> : "—",
          ])}
        />
      )}
    </div>
  );
}
