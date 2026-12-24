import { notFound } from "next/navigation";

import { postInvoiceAction } from "@/app/actions/ar";
import { InlineAction } from "@/components/workspace/inline-action";
import { PageHeader } from "@/components/workspace/page-header";
import { RecordTable } from "@/components/workspace/record-table";
import { StatusBadge } from "@/components/workspace/status-badge";
import { createReadClient } from "@/lib/supabase/read";
import { requireWorkspace } from "@/lib/workspace/access";
import { displayMoney } from "@/lib/workspace/format";

export default async function InvoiceDetailPage({ params }: { params: Promise<{ id: string }> }) {
  const { company } = await requireWorkspace();
  const { id } = await params;
  const supabase = await createReadClient();
  const { data: invoice } = await supabase
    .from("sales_invoices")
    .select("id, invoice_number, invoice_date, due_date, status, total, outstanding_amount, journal_id")
    .eq("company_id", company.id)
    .eq("id", id)
    .maybeSingle();
  if (!invoice) notFound();
  const { data: lines } = await supabase
    .from("sales_invoice_lines")
    .select("id, description, quantity, unit_price, line_total")
    .eq("invoice_id", id)
    .order("line_number");

  return (
    <div className="space-y-6">
      <PageHeader
        title={invoice.invoice_number ?? "Invois draf"}
        description={`${invoice.invoice_date} · ${displayMoney(invoice.total)}`}
      />
      <div className="flex items-center gap-3">
        <StatusBadge status={invoice.status} />
        {invoice.status === "draft" ? <InlineAction action={postInvoiceAction} id={invoice.id} label="Pos invois" /> : null}
      </div>
      <RecordTable
        columns={["Keterangan", "Kuantiti", "Harga", "Jumlah"]}
        rows={(lines ?? []).map((line) => [line.description, line.quantity, displayMoney(line.unit_price), displayMoney(line.line_total)])}
      />
    </div>
  );
}
