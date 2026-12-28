import Link from "next/link";

import { createOrderAction, reverseFulfilmentAction } from "@/app/actions/ar";
import { ActionForm } from "@/components/workspace/action-form";
import { EmptyState } from "@/components/workspace/empty-state";
import { DocumentLinesEditor } from "@/components/workspace/document-lines-editor";
import { Field, SelectField } from "@/components/workspace/field";
import { PageHeader } from "@/components/workspace/page-header";
import { RecordTable } from "@/components/workspace/record-table";
import { StatusBadge } from "@/components/workspace/status-badge";
import { t } from "@/lib/i18n/messages";
import { hasPermission, requireWorkspace } from "@/lib/workspace/access";
import { todayIso } from "@/lib/workspace/format";
import { customerOptions } from "@/lib/workspace/lookups";
import { companySelect } from "@/lib/workspace/query";
import { createReadClient } from "@/lib/supabase/read";

export default async function SalesOrdersPage() {
  const { session, company, locale } = await requireWorkspace();
  const can = (permission: string) => hasPermission(session, permission);
  const [rows, customers] = await Promise.all([
    companySelect<{ id: string; order_number: string | null; order_date: string; status: string }>(
      "sales_orders",
      "id, order_number, order_date, status",
      company.id,
      { column: "order_date" },
    ),
    customerOptions(company.id),
  ]);
  const supabase = await createReadClient();
  const { data: fulfilments } = await supabase
    .from("sales_order_fulfilments")
    .select("id, order_id, fulfilment_number, fulfilment_date, status")
    .eq("company_id", company.id)
    .order("fulfilment_date", { ascending: false });

  return (
    <div className="space-y-6">
      <PageHeader title={t(locale, "salesOrders")} description="Pesanan jualan tidak mengiktiraf hasil sehingga invois dipos." />
      <ActionForm action={createOrderAction} allowed={can("ar.order.create")} submitLabel={t(locale, "create")}>
        <SelectField label="Pelanggan" name="customerId" options={customers} required />
        <Field label="Tarikh" name="orderDate" type="date" defaultValue={todayIso()} required />
        <DocumentLinesEditor mode="quantityPrice" />
      </ActionForm>
      {rows.length === 0 ? (
        <EmptyState title={t(locale, "emptyTitle")} body={t(locale, "emptyBody")} />
      ) : (
        <RecordTable
          columns={["Nombor", "Tarikh", "Status"]}
          rows={rows.map((row) => [
            <Link key={row.id} href={`/app/sales/orders/${row.id}`} className="underline">{row.order_number}</Link>,
            row.order_date,
            <StatusBadge key={`${row.id}-status`} status={row.status} />,
          ])}
        />
      )}
      {(fulfilments ?? []).filter((row) => row.status === "posted").map((row) => (
        <ActionForm key={row.id} action={reverseFulfilmentAction} allowed={can("ar.order.create")} submitLabel={`Songsang ${row.fulfilment_number}`}>
          <input type="hidden" name="id" value={row.id} />
          <input type="hidden" name="orderId" value={row.order_id} />
          <Field label="Sebab songsangan" name="reason" required />
        </ActionForm>
      ))}
    </div>
  );
}
