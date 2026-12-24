import { createOrderAction } from "@/app/actions/ar";
import { ActionForm } from "@/components/workspace/action-form";
import { EmptyState } from "@/components/workspace/empty-state";
import { Field, SelectField } from "@/components/workspace/field";
import { PageHeader } from "@/components/workspace/page-header";
import { RecordTable } from "@/components/workspace/record-table";
import { StatusBadge } from "@/components/workspace/status-badge";
import { t } from "@/lib/i18n/messages";
import { requireWorkspace } from "@/lib/workspace/access";
import { todayIso } from "@/lib/workspace/format";
import { customerOptions } from "@/lib/workspace/lookups";
import { companySelect } from "@/lib/workspace/query";

export default async function SalesOrdersPage() {
  const { company, locale } = await requireWorkspace();
  const [rows, customers] = await Promise.all([
    companySelect<{ id: string; order_number: string | null; order_date: string; status: string }>(
      "sales_orders",
      "id, order_number, order_date, status",
      company.id,
      { column: "order_date" },
    ),
    customerOptions(company.id),
  ]);

  return (
    <div className="space-y-6">
      <PageHeader title={t(locale, "salesOrders")} description="Pesanan jualan tidak mengiktiraf hasil sehingga invois dipos." />
      <ActionForm action={createOrderAction} submitLabel={t(locale, "create")}>
        <SelectField label="Pelanggan" name="customerId" options={customers} required />
        <Field label="Tarikh" name="orderDate" type="date" defaultValue={todayIso()} required />
        <Field label="Keterangan" name="description" required />
        <Field label="Kuantiti" name="quantity" defaultValue="1" required />
        <Field label="Harga unit" name="unitPrice" required />
      </ActionForm>
      {rows.length === 0 ? (
        <EmptyState title={t(locale, "emptyTitle")} body={t(locale, "emptyBody")} />
      ) : (
        <RecordTable
          columns={["Nombor", "Tarikh", "Status"]}
          rows={rows.map((row) => [row.order_number ?? "Draf", row.order_date, <StatusBadge key={row.id} status={row.status} />])}
        />
      )}
    </div>
  );
}
