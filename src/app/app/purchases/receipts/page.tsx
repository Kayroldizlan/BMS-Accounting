import { createGoodsReceiptAction, postGoodsReceiptAction, reverseGoodsReceiptAction } from "@/app/actions/ap";
import { ActionForm } from "@/components/workspace/action-form";
import { EmptyState } from "@/components/workspace/empty-state";
import { Field, SelectField } from "@/components/workspace/field";
import { InlineAction } from "@/components/workspace/inline-action";
import { PageHeader } from "@/components/workspace/page-header";
import { RecordTable } from "@/components/workspace/record-table";
import { StatusBadge } from "@/components/workspace/status-badge";
import { createReadClient } from "@/lib/supabase/read";
import { t } from "@/lib/i18n/messages";
import { hasPermission, requireWorkspace } from "@/lib/workspace/access";
import { todayIso } from "@/lib/workspace/format";
import { companySelect } from "@/lib/workspace/query";

export default async function GoodsReceiptsPage() {
  const { session, company, locale } = await requireWorkspace();
  const can = (permission: string) => hasPermission(session, permission);
  const supabase = await createReadClient();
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
      <ActionForm action={createGoodsReceiptAction} allowed={can("ap.grn.create")} submitLabel={t(locale, "create")}>
        <SelectField label="Pesanan belian" name="purchaseOrderId" options={orders.map((row) => ({ value: row.id, label: row.po_number ?? row.id }))} required />
        <Field label="Tarikh" name="receiptDate" type="date" defaultValue={todayIso()} required />
        <Field label="Rujukan DO" name="deliveryOrderReference" />
        {(lines ?? []).length === 0 ? (
          <p className="text-sm text-muted-foreground">Tiada baris pesanan belian. Cipta pesanan dahulu.</p>
        ) : (
          (lines ?? []).map((line) => (
            <div key={line.id} className="grid gap-2 rounded-xl border p-3 sm:grid-cols-[1fr_8rem]">
              <input type="hidden" name="purchaseOrderLineId" value={line.id} />
              <p className="text-sm">{line.description}</p>
              <input name="quantity" inputMode="decimal" defaultValue="0" className="h-8 rounded-lg border bg-background px-2 text-sm" aria-label={`Kuantiti ${line.description}`} />
            </div>
          ))
        )}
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
            row.status === "draft" ? <InlineAction key={`${row.id}-p`} action={postGoodsReceiptAction} allowed={can("ap.grn.post")} id={row.id} label="Pos" /> : row.status === "posted" ? (
              <ActionForm key={`${row.id}-r`} action={reverseGoodsReceiptAction} allowed={can("ap.grn.reverse")} submitLabel="Songsang">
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
