import { postStockAction } from "@/app/actions/ops";
import { ActionForm } from "@/components/workspace/action-form";
import { EmptyState } from "@/components/workspace/empty-state";
import { Field, SelectField } from "@/components/workspace/field";
import { PageHeader } from "@/components/workspace/page-header";
import { RecordTable } from "@/components/workspace/record-table";
import { StatusBadge } from "@/components/workspace/status-badge";
import { t } from "@/lib/i18n/messages";
import { requireWorkspace } from "@/lib/workspace/access";
import { todayIso } from "@/lib/workspace/format";
import { productOptions } from "@/lib/workspace/lookups";
import { companySelect } from "@/lib/workspace/query";

export default async function StockPage() {
  const { company, locale } = await requireWorkspace();
  const [rows, products] = await Promise.all([
    companySelect<{ id: string; movement_date: string; movement_type: string; quantity: string; status: string }>(
      "stock_movements",
      "id, movement_date, movement_type, quantity, status",
      company.id,
      { column: "movement_date" },
    ),
    productOptions(company.id),
  ]);

  return (
    <div className="space-y-6">
      <PageHeader
        title={t(locale, "stock")}
        description="Andaian: stok masuk mendebit inventori dan mengkredit tunai. Keluar dan jualan mendebit kos jualan dan mengkredit inventori."
      />
      <ActionForm action={postStockAction} submitLabel={t(locale, "post")}>
        <SelectField label="Produk" name="productId" options={products} required />
        <Field label="Tarikh" name="date" type="date" defaultValue={todayIso()} required />
        <SelectField
          label="Jenis"
          name="movementType"
          options={[
            { value: "receipt", label: "Masuk" },
            { value: "issue", label: "Keluar" },
            { value: "adjustment", label: "Pelarasan" },
          ]}
        />
        <Field label="Kuantiti" name="quantity" required />
        <Field label="Kos unit" name="unitCost" defaultValue="0" />
      </ActionForm>
      {rows.length === 0 ? (
        <EmptyState title={t(locale, "emptyTitle")} body={t(locale, "emptyBody")} />
      ) : (
        <RecordTable
          columns={["Tarikh", "Jenis", "Kuantiti", "Status"]}
          rows={rows.map((row) => [row.movement_date, row.movement_type, row.quantity, <StatusBadge key={row.id} status={row.status} />])}
        />
      )}
    </div>
  );
}
