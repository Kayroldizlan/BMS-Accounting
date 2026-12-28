import Link from "next/link";
import { notFound } from "next/navigation";

import { PrintDocumentButton } from "@/components/documents/print-document-button";
import {
  SalesDocument,
  companyPartyLines,
  customerPartyLines,
  formatAddress,
} from "@/components/documents/sales-document";
import { createReadClient } from "@/lib/supabase/read";
import { requireWorkspace } from "@/lib/workspace/access";

export default async function QuotationDetailPage({ params }: { params: Promise<{ id: string }> }) {
  const { company } = await requireWorkspace();
  const { id } = await params;
  const supabase = await createReadClient();

  const { data: quotation } = await supabase
    .from("sales_quotations")
    .select("id, customer_id, quotation_number, quotation_date, expiry_date, status, subtotal, tax_total, total, terms")
    .eq("company_id", company.id)
    .eq("id", id)
    .maybeSingle();
  if (!quotation) notFound();

  const [{ data: lines }, { data: companyRow }, { data: customer }, { data: address }] = await Promise.all([
    supabase
      .from("sales_quotation_lines")
      .select("id, description, quantity, unit_price, tax_amount, line_total")
      .eq("quotation_id", id)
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
      .eq("id", quotation.customer_id)
      .maybeSingle(),
    supabase
      .from("customer_addresses")
      .select("line1, line2, city, state, postcode, country")
      .eq("company_id", company.id)
      .eq("customer_id", quotation.customer_id)
      .eq("address_type", "billing")
      .maybeSingle(),
  ]);

  const companyCurrency = companyRow?.base_currency ?? null;
  const customerCurrency = customer?.currency ?? null;
  const amountCurrency = companyCurrency ?? customerCurrency;
  const currencyNotes = [
    companyCurrency ? `Mata wang syarikat: ${companyCurrency}` : null,
    customerCurrency ? `Mata wang pelanggan: ${customerCurrency}` : null,
    "Sebut harga tidak menyimpan medan mata wang.",
  ].filter((note): note is string => Boolean(note));

  return (
    <div className="space-y-4">
      <div className="flex flex-wrap items-center gap-3" data-print-hide>
        <Link href="/app/sales/quotations" className="text-sm underline">
          Kembali ke senarai
        </Link>
        <PrintDocumentButton />
      </div>
      <SalesDocument
        documentTitle="Sebut harga"
        documentNumber={quotation.quotation_number}
        status={quotation.status}
        unofficialDraft={quotation.status === "draft"}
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
          { label: "Tarikh", value: quotation.quotation_date },
          { label: "Tarikh tamat", value: quotation.expiry_date },
        ]}
        currencyNotes={currencyNotes}
        amountCurrency={amountCurrency}
        lines={(lines ?? []).map((line) => ({
          id: line.id,
          description: line.description,
          quantity: line.quantity,
          unitPrice: line.unit_price,
          taxAmount: line.tax_amount,
          lineTotal: line.line_total,
        }))}
        subtotal={quotation.subtotal}
        taxTotal={quotation.tax_total}
        total={quotation.total}
        terms={quotation.terms}
      />
    </div>
  );
}
