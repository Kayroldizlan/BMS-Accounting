import { notFound } from "next/navigation";

import { convertRequisitionAction } from "@/app/actions/ap";
import { ActionForm } from "@/components/workspace/action-form";
import { Denied } from "@/components/workspace/denied";
import { Field, SelectField } from "@/components/workspace/field";
import { PageHeader } from "@/components/workspace/page-header";
import { RecordTable } from "@/components/workspace/record-table";
import { StatusBadge } from "@/components/workspace/status-badge";
import { createReadClient } from "@/lib/supabase/read";
import { hasPermission, requireWorkspace } from "@/lib/workspace/access";
import { displayMoney, todayIso } from "@/lib/workspace/format";
import { supplierOptions } from "@/lib/workspace/lookups";

export default async function RequisitionDetailPage({ params }: { params: Promise<{ id: string }> }) {
  const { session, company } = await requireWorkspace();
  if (!session.demo && !hasPermission(session, "ap.po.create") && !hasPermission(session, "ap.requisition.create")) {
    return <Denied message="Anda tidak mempunyai kebenaran untuk halaman ini." />;
  }
  const { id } = await params;
  const supabase = await createReadClient();
  const { data: requisition } = await supabase
    .from("purchase_requisitions")
    .select("id, requisition_number, requested_date, status, description, estimated_amount")
    .eq("company_id", company.id)
    .eq("id", id)
    .maybeSingle();
  if (!requisition) notFound();

  const [{ data: lines }, suppliers] = await Promise.all([
    supabase
      .from("purchase_requisition_lines")
      .select("id, line_number, description, quantity, converted_quantity, estimated_unit_price")
      .eq("requisition_id", id)
      .order("line_number"),
    supplierOptions(company.id),
  ]);
  const openLines = (lines ?? []).filter((line) => Number(line.converted_quantity) < Number(line.quantity));
  const canConvert = hasPermission(session, "ap.po.create")
    && (requisition.status === "approved" || requisition.status === "partially_converted")
    && openLines.length > 0;

  return (
    <div className="space-y-6">
      <PageHeader
        title={requisition.requisition_number ?? "Permintaan belian"}
        description={`${requisition.requested_date} · Anggaran ${displayMoney(requisition.estimated_amount)}. Penukaran mencipta pesanan belian dan tidak mengepos jurnal.`}
      />
      <StatusBadge status={requisition.status} />
      {requisition.description ? <p className="text-sm">{requisition.description}</p> : null}
      <RecordTable
        columns={["Baris", "Keterangan", "Diminta", "Ditukar", "Baki", "Anggaran harga"]}
        rows={(lines ?? []).map((line) => [
          String(line.line_number),
          line.description,
          line.quantity,
          line.converted_quantity,
          String(Number(line.quantity) - Number(line.converted_quantity)),
          displayMoney(line.estimated_unit_price),
        ])}
      />
      {canConvert ? (
        <ActionForm action={convertRequisitionAction} submitLabel="Tukar kepada pesanan belian">
          <input type="hidden" name="id" value={requisition.id} />
          <SelectField label="Pembekal" name="supplierId" options={suppliers} required />
          <Field label="Tarikh pesanan" name="orderDate" type="date" defaultValue={todayIso()} required />
          <p className="text-sm text-muted-foreground">
            Masukkan kuantiti untuk baris yang hendak ditukar. Kuantiti tidak boleh melebihi baki. Status permintaan menjadi sebahagian ditukar atau telah ditukar.
          </p>
          {openLines.map((line) => {
            const remaining = String(Number(line.quantity) - Number(line.converted_quantity));
            return (
              <div key={line.id} className="grid gap-2 rounded-xl border p-3 sm:grid-cols-3">
                <input type="hidden" name="requisitionLineId" value={line.id} />
                <input type="hidden" name="description" value={line.description} />
                <p className="text-sm sm:col-span-3">{line.description} · baki {remaining}</p>
                <label className="grid gap-1 text-sm">
                  Kuantiti
                  <input name="quantity" inputMode="decimal" defaultValue="0" className="h-8 rounded-lg border bg-background px-2" />
                </label>
                <label className="grid gap-1 text-sm">
                  Harga unit
                  <input name="unitPrice" inputMode="decimal" defaultValue={line.estimated_unit_price} className="h-8 rounded-lg border bg-background px-2" />
                </label>
              </div>
            );
          })}
        </ActionForm>
      ) : (
        <p className="text-sm text-muted-foreground">
          Penukaran hanya tersedia untuk permintaan yang diluluskan atau sebahagian ditukar, dan hanya jika masih ada baki kuantiti.
        </p>
      )}
    </div>
  );
}
