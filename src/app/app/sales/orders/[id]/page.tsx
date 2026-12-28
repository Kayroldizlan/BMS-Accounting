import { notFound } from "next/navigation";

import { fulfilOrderAction, reverseFulfilmentAction } from "@/app/actions/ar";
import { ActionForm } from "@/components/workspace/action-form";
import { Field } from "@/components/workspace/field";
import { PageHeader } from "@/components/workspace/page-header";
import { RecordTable } from "@/components/workspace/record-table";
import { StatusBadge } from "@/components/workspace/status-badge";
import { createReadClient } from "@/lib/supabase/read";
import { hasPermission, requireWorkspace } from "@/lib/workspace/access";
import { todayIso } from "@/lib/workspace/format";

export default async function SalesOrderDetailPage({ params }: { params: Promise<{ id: string }> }) {
  const { session, company } = await requireWorkspace();
  const can = (permission: string) => hasPermission(session, permission);
  const { id } = await params;
  const supabase = await createReadClient();
  const { data: order } = await supabase
    .from("sales_orders")
    .select("id, order_number, order_date, status")
    .eq("company_id", company.id)
    .eq("id", id)
    .maybeSingle();
  if (!order) notFound();

  const [{ data: lines }, { data: fulfilments }] = await Promise.all([
    supabase
      .from("sales_order_lines")
      .select("id, line_number, description, quantity, fulfilled_quantity, invoiced_quantity")
      .eq("order_id", id)
      .order("line_number"),
    supabase
      .from("sales_order_fulfilments")
      .select("id, fulfilment_number, fulfilment_date, status")
      .eq("order_id", id)
      .order("fulfilment_date", { ascending: false }),
  ]);

  const openLines = (lines ?? []).filter((line) => Number(line.fulfilled_quantity) < Number(line.quantity));

  return (
    <div className="space-y-6">
      <PageHeader
        title={order.order_number}
        description={`${order.order_date} · Pemenuhan mengemas kini kuantiti sahaja dan tidak mengepos jurnal.`}
      />
      <StatusBadge status={order.status} />
      <RecordTable
        columns={["Baris", "Keterangan", "Dipesan", "Dipenuhi", "Diinvois"]}
        rows={(lines ?? []).map((line) => [
          String(line.line_number),
          line.description,
          line.quantity,
          line.fulfilled_quantity,
          line.invoiced_quantity,
        ])}
      />
      {order.status === "open" && openLines.length > 0 ? (
        <ActionForm action={fulfilOrderAction} allowed={can("ar.order.create")} submitLabel="Rekod pemenuhan">
          <input type="hidden" name="orderId" value={order.id} />
          <Field label="Tarikh pemenuhan" name="fulfilmentDate" type="date" defaultValue={todayIso()} required />
          {openLines.map((line) => (
            <div key={line.id} className="grid gap-2 rounded-xl border p-3 sm:grid-cols-[1fr_8rem]">
              <input type="hidden" name="orderLineId" value={line.id} />
              <p className="text-sm">{line.description} · baki {String(Number(line.quantity) - Number(line.fulfilled_quantity))}</p>
              <input name="quantity" inputMode="decimal" defaultValue="0" className="h-8 rounded-lg border bg-background px-2 text-sm" aria-label={`Kuantiti ${line.description}`} />
            </div>
          ))}
        </ActionForm>
      ) : null}
      {(fulfilments ?? []).map((row) => (
        <div key={row.id} className="space-y-2 rounded-xl border p-3">
          <p className="text-sm">{row.fulfilment_number} · {row.fulfilment_date}</p>
          <StatusBadge status={row.status} />
          {row.status === "posted" ? (
            <ActionForm action={reverseFulfilmentAction} allowed={can("ar.order.create")} submitLabel="Songsang pemenuhan">
              <input type="hidden" name="id" value={row.id} />
              <input type="hidden" name="orderId" value={order.id} />
              <Field label="Sebab" name="reason" required />
            </ActionForm>
          ) : null}
        </div>
      ))}
    </div>
  );
}
