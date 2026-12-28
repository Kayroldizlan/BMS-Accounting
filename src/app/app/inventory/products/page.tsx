import { createProductAction } from "@/app/actions/ops";
import { ActionForm } from "@/components/workspace/action-form";
import { EmptyState } from "@/components/workspace/empty-state";
import { Field, SelectField } from "@/components/workspace/field";
import { PageHeader } from "@/components/workspace/page-header";
import { RecordTable } from "@/components/workspace/record-table";
import { t } from "@/lib/i18n/messages";
import { hasPermission, requireWorkspace } from "@/lib/workspace/access";
import { displayMoney } from "@/lib/workspace/format";
import { companySelect } from "@/lib/workspace/query";

export default async function ProductsPage() {
  const { session, company, locale } = await requireWorkspace();
  const can = (permission: string) => hasPermission(session, permission);
  const rows = await companySelect<{ id: string; sku: string; name: string; product_type: string; sale_price: string; quantity_on_hand: string; track_stock: boolean }>(
    "products",
    "id, sku, name, product_type, sale_price, quantity_on_hand, track_stock",
    company.id,
    { column: "sku", ascending: true },
  );

  return (
    <div className="space-y-6">
      <PageHeader title={t(locale, "products")} />
      <ActionForm action={createProductAction} allowed={can("inventory.manage")} submitLabel={t(locale, "create")}>
        <Field label="SKU" name="sku" required />
        <Field label="Nama" name="name" required />
        <SelectField label="Jenis" name="productType" options={[{ value: "goods", label: "Barangan" }, { value: "service", label: "Servis" }]} />
        <Field label="Harga jual" name="salePrice" defaultValue="0" />
        <Field label="Kos" name="costPrice" defaultValue="0" />
        <label className="flex items-center gap-2 text-sm"><input type="checkbox" name="trackStock" value="1" defaultChecked /> Jejak stok</label>
      </ActionForm>
      {rows.length === 0 ? (
        <EmptyState title={t(locale, "emptyTitle")} body={t(locale, "emptyBody")} />
      ) : (
        <RecordTable
          columns={["SKU", "Nama", "Jenis", "Harga", "Kuantiti"]}
          rows={rows.map((row) => [row.sku, row.name, row.product_type, displayMoney(row.sale_price), row.track_stock ? row.quantity_on_hand : "—"])}
        />
      )}
    </div>
  );
}
