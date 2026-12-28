import { postStockAction } from "@/app/actions/ops";
import { ActionForm } from "@/components/workspace/action-form";
import { CorrectionPanel } from "@/components/workspace/correction-panel";
import { EmptyState } from "@/components/workspace/empty-state";
import { Field, SelectField } from "@/components/workspace/field";
import { PageHeader } from "@/components/workspace/page-header";
import { RecordTable } from "@/components/workspace/record-table";
import { StatusBadge } from "@/components/workspace/status-badge";
import { t } from "@/lib/i18n/messages";
import { hasPermission, requireWorkspace } from "@/lib/workspace/access";
import { todayIso } from "@/lib/workspace/format";
import { productOptions } from "@/lib/workspace/lookups";
import { companySelect } from "@/lib/workspace/query";

const MOVEMENT_LABELS: Record<string, string> = {
  receipt: "Masuk",
  issue: "Keluar",
  adjustment: "Pelarasan",
  sale: "Jualan",
};

export default async function StockPage() {
  const { session, company, locale } = await requireWorkspace();
  const canWrite = hasPermission(session, "inventory.manage");
  const [rows, products, catalog] = await Promise.all([
    companySelect<{ id: string; product_id: string; movement_date: string; movement_type: string; quantity: string; reference: string | null; status: string }>(
      "stock_movements",
      "id, product_id, movement_date, movement_type, quantity, reference, status",
      company.id,
      { column: "movement_date" },
    ),
    productOptions(company.id, true),
    companySelect<{ id: string; sku: string; name: string }>("products", "id, sku, name", company.id),
  ]);
  const saleRefs = rows
    .filter((row) => row.movement_type === "sale" && row.reference && /^[0-9a-f-]{36}$/i.test(row.reference))
    .map((row) => row.reference as string);
  const sales = await companySelect<{ id: string; sale_number: string | null }>(
    "cash_sales",
    "id, sale_number",
    company.id,
    undefined,
    { column: "id", values: [...new Set(saleRefs)] },
  );
  const productName = new Map(catalog.map((row) => [row.id, `${row.sku} · ${row.name}`]));
  const saleName = new Map(sales.map((row) => [row.id, row.sale_number ?? "Jualan tunai"]));
  const product = (id: string) => productName.get(id) ?? "—";
  const movement = (type: string) => MOVEMENT_LABELS[type] ?? type;

  return (
    <div className="space-y-6">
      <PageHeader
        title={t(locale, "stock")}
        description="Andaian: stok masuk mendebit inventori dan mengkredit tunai. Keluar dan jualan mendebit kos jualan dan mengkredit inventori."
      />
      {canWrite ? (
        <ActionForm action={postStockAction} submitLabel={t(locale, "post")}>
          <SelectField label="Produk" name="productId" options={products} required />
          <Field label="Tarikh" name="date" type="date" defaultValue={todayIso()} required />
          <SelectField
            label="Jenis"
            name="movementType"
            options={[
              { value: "receipt", label: "Masuk" },
              { value: "issue", label: "Keluar" },
              { value: "adjustment", label: "Pelarasan (gunakan kuantiti negatif untuk kurangkan)" },
            ]}
            required
          />
          <Field label="Kuantiti" name="quantity" required />
          <Field label="Kos unit (kosong = kos produk)" name="unitCost" />
        </ActionForm>
      ) : null}
      {rows.length === 0 ? (
        <EmptyState title={t(locale, "emptyTitle")} body={t(locale, "emptyBody")} />
      ) : (
        <RecordTable
          columns={["Tarikh", "Produk", "Jenis", "Kuantiti", "Rujukan", "Status"]}
          rows={rows.map((row) => [
            row.movement_date,
            product(row.product_id),
            movement(row.movement_type),
            row.quantity,
            (row.reference && saleName.get(row.reference)) || row.reference || "—",
            <StatusBadge key={row.id} status={row.status} />,
          ])}
        />
      )}
      <CorrectionPanel
        session={session}
        companyId={company.id}
        records={rows.map((row) => ({
          type: "stock_movement",
          id: row.id,
          status: row.status,
          blocked: row.movement_type === "sale" && Boolean(row.reference && saleName.has(row.reference)),
          label: `${row.movement_date} · ${product(row.product_id)} · ${movement(row.movement_type)} ${row.quantity}`,
        }))}
      />
    </div>
  );
}
