import Link from "next/link";
import { notFound } from "next/navigation";

import { cancelInvoiceAction, postInvoiceAction } from "@/app/actions/ar";
import { PrintDocumentButton } from "@/components/documents/print-document-button";
import {
  SalesDocument,
  companyPartyLines,
  customerPartyLines,
  formatAddress,
} from "@/components/documents/sales-document";
import { InlineAction } from "@/components/workspace/inline-action";
import { RecordTable } from "@/components/workspace/record-table";
import { creditNoteHref, invoiceActions } from "@/lib/accounting/corrections";
import { createReadClient } from "@/lib/supabase/read";
import { hasPermission, requireWorkspace } from "@/lib/workspace/access";

const EVENT_LABELS: Record<string, string> = {
  created: "Dicipta",
  approved: "Diluluskan",
  posted: "Dipos",
  cancelled: "Dibatalkan",
  credited: "Nota kredit dipos",
  credit_reversed: "Nota kredit disongsangkan",
};

export default async function InvoiceDetailPage({ params }: { params: Promise<{ id: string }> }) {
  const { session, company } = await requireWorkspace();
  const { id } = await params;
  const supabase = await createReadClient();
  const { data: invoice } = await supabase
    .from("sales_invoices")
    .select("id, customer_id, invoice_number, invoice_date, due_date, currency, status, subtotal, tax_total, total, outstanding_amount")
    .eq("company_id", company.id)
    .eq("id", id)
    .maybeSingle();
  if (!invoice) notFound();

  const [{ data: lines }, { data: companyRow }, { data: customer }, { data: address }, { data: events }] = await Promise.all([
    supabase
      .from("sales_invoice_lines")
      .select("id, description, quantity, unit_price, tax_amount, line_total")
      .eq("invoice_id", id)
      .order("line_number"),
    supabase
      .from("companies")
      .select("legal_name, registration_no, tin, base_currency")
      .eq("id", company.id)
      .maybeSingle(),
    supabase
      .from("customers")
      .select("name, customer_code, registration_no, tin, sst_registration_no, email, phone, currency")
      .eq("company_id", company.id)
      .eq("id", invoice.customer_id)
      .maybeSingle(),
    supabase
      .from("customer_addresses")
      .select("line1, line2, city, state, postcode, country")
      .eq("company_id", company.id)
      .eq("customer_id", invoice.customer_id)
      .eq("address_type", "billing")
      .maybeSingle(),
    supabase
      .from("sales_invoice_events")
      .select("id, event_type, created_at")
      .eq("company_id", company.id)
      .eq("invoice_id", id)
      .order("created_at"),
  ]);

  const unofficialDraft = invoice.status === "draft" && !invoice.invoice_number;
  const actions = invoiceActions(
    { status: invoice.status, outstanding: invoice.outstanding_amount },
    (permission) => hasPermission(session, permission),
  );

  return (
    <div className="space-y-4">
      <div className="flex flex-wrap items-center gap-3" data-print-hide>
        <Link href="/app/sales/invoices" className="text-sm underline">
          Kembali ke senarai
        </Link>
        <PrintDocumentButton />
        {actions.post ? <InlineAction action={postInvoiceAction} id={invoice.id} label="Pos invois" /> : null}
        {actions.cancel ? <InlineAction action={cancelInvoiceAction} id={invoice.id} label="Batal invois" /> : null}
        {actions.credit ? (
          <Link href={creditNoteHref(invoice.id)} className="text-sm underline">
            Cipta nota kredit
          </Link>
        ) : null}
      </div>
      <SalesDocument
        documentTitle="Invois"
        documentNumber={invoice.invoice_number}
        status={invoice.status}
        unofficialDraft={unofficialDraft}
        company={{
          name: companyRow?.legal_name ?? company.legalName,
          lines: companyPartyLines(companyRow ?? {}),
        }}
        customer={{
          name: customer?.name ?? "Pelanggan tidak dijumpai",
          lines: customer
            ? customerPartyLines(
                customer,
                formatAddress([
                  address?.line1,
                  address?.line2,
                  address?.postcode,
                  address?.city,
                  address?.state,
                  address?.country,
                ]),
              )
            : [],
        }}
        meta={[
          { label: "Tarikh invois", value: invoice.invoice_date },
          { label: "Tarikh akhir", value: invoice.due_date },
          { label: "Mata wang", value: invoice.currency },
        ]}
        currencyNotes={[]}
        amountCurrency={invoice.currency}
        lines={(lines ?? []).map((line) => ({
          id: line.id,
          description: line.description,
          quantity: line.quantity,
          unitPrice: line.unit_price,
          taxAmount: line.tax_amount,
          lineTotal: line.line_total,
        }))}
        subtotal={invoice.subtotal}
        taxTotal={invoice.tax_total}
        total={invoice.total}
      />
      {events && events.length > 0 ? (
        <section className="space-y-2" data-print-hide>
          <h2 className="text-sm font-medium">Sejarah invois</h2>
          <RecordTable
            columns={["Masa (UTC)", "Peristiwa"]}
            rows={events.map((event) => [
              String(event.created_at).slice(0, 19).replace("T", " "),
              EVENT_LABELS[event.event_type] ?? event.event_type,
            ])}
          />
        </section>
      ) : null}
    </div>
  );
}
