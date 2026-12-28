import "server-only";

import { formatMoney, parseMoney } from "@/lib/accounting/money";
import { createClient } from "@/lib/supabase/server";
import {
  buildSubmissionEnvelope,
  mapArDocumentToMyInvois,
  type ArMappedDocument,
  type ArMyInvoisSource,
  type ArParty,
} from "@/lib/myinvois/ar-mapping";
import { derivedTaxPercent, taxPercent } from "@/lib/myinvois/readiness";

function decimalText(value: string | number): string {
  return formatMoney(parseMoney(String(value)));
}

function subtractDecimal(left: string | number, right: string | number): string {
  return formatMoney(parseMoney(decimalText(left)) - parseMoney(decimalText(right)));
}

function schemeFor(customerType: string, residency: string): ArParty["registrationScheme"] {
  if (customerType === "business") return "BRN";
  return residency === "foreign" ? "PASSPORT" : "NRIC";
}

export async function prepareMyInvoisDocument(
  companyId: string,
  sourceType: ArMyInvoisSource,
  sourceId: string,
) {
  const supabase = await createClient();
  const { data: company } = await supabase
    .from("companies")
    .select("legal_name, registration_no, tin")
    .eq("id", companyId)
    .maybeSingle();
  const { data: settings } = await supabase.from("ar_settings").select("*").eq("company_id", companyId).maybeSingle();
  if (!company || !settings) throw new Error("Company MyInvois profile is incomplete");
  const defaultClassification: string | null = settings.default_classification_code ?? null;

  let customerId: string;
  let codeNumber: string;
  let issueDate: string;
  let currency = "MYR";
  let exchangeRate = "1";
  let subtotal: string;
  let taxTotal: string;
  let total: string;
  let lines: ArMappedDocument["lines"] = [];
  let originalInvoiceNumber: string | null = null;
  let originalInvoiceUuid: string | null = null;

  if (sourceType === "sales_invoice") {
    const { data: invoice } = await supabase
      .from("sales_invoices")
      .select("*")
      .eq("id", sourceId)
      .eq("company_id", companyId)
      .maybeSingle();
    if (!invoice?.invoice_number) throw new Error("Posted invoice number is required");
    customerId = invoice.customer_id;
    codeNumber = invoice.invoice_number;
    issueDate = invoice.invoice_date;
    currency = invoice.currency;
    exchangeRate = String(invoice.exchange_rate);
    subtotal = decimalText(invoice.subtotal);
    taxTotal = decimalText(invoice.tax_total);
    total = decimalText(invoice.total);
    const { data: invoiceLines } = await supabase
      .from("sales_invoice_lines")
      .select("*")
      .eq("invoice_id", sourceId)
      .order("line_number");
    lines = (invoiceLines ?? []).map((line) => ({
      description: line.description,
      quantity: String(line.quantity),
      unitPrice: String(line.unit_price),
      lineNet: String(line.line_net),
      taxAmount: String(line.tax_amount),
      taxRate: taxPercent(line.tax_rate),
      classificationCode: line.classification_code || defaultClassification,
    }));
  } else if (sourceType === "sales_credit_note") {
    const { data: note } = await supabase
      .from("sales_credit_notes")
      .select("*")
      .eq("id", sourceId)
      .eq("company_id", companyId)
      .maybeSingle();
    if (!note?.credit_note_number || note.status !== "posted") throw new Error("Posted credit note number is required");
    const { data: invoice } = await supabase
      .from("sales_invoices")
      .select("invoice_number, currency, exchange_rate")
      .eq("id", note.invoice_id)
      .maybeSingle();
    const { data: submission } = await supabase
      .from("ar_myinvois_submissions")
      .select("lhdn_uuid")
      .eq("source_type", "sales_invoice")
      .eq("source_id", note.invoice_id)
      .eq("status", "valid")
      .maybeSingle();
    customerId = note.customer_id;
    codeNumber = note.credit_note_number;
    issueDate = note.credit_date;
    currency = invoice?.currency ?? "MYR";
    exchangeRate = String(invoice?.exchange_rate ?? "1");
    subtotal = subtractDecimal(note.total, note.tax_total);
    taxTotal = decimalText(note.tax_total);
    total = decimalText(note.total);
    originalInvoiceNumber = invoice?.invoice_number ?? null;
    originalInvoiceUuid = submission?.lhdn_uuid ?? null;
    const { data: noteLines } = await supabase.from("sales_credit_note_lines").select("*").eq("credit_note_id", sourceId);
    lines = (noteLines ?? []).map((line) => ({
      description: line.description,
      quantity: "1",
      unitPrice: subtractDecimal(line.amount, line.tax_amount),
      lineNet: subtractDecimal(line.amount, line.tax_amount),
      taxAmount: decimalText(line.tax_amount),
      taxRate: derivedTaxPercent(subtractDecimal(line.amount, line.tax_amount), line.tax_amount),
      classificationCode: defaultClassification ?? "022",
    }));
  } else {
    const { data: note } = await supabase
      .from("sales_debit_notes")
      .select("*")
      .eq("id", sourceId)
      .eq("company_id", companyId)
      .maybeSingle();
    if (!note?.debit_note_number) throw new Error("Posted debit note number is required");
    customerId = note.customer_id;
    codeNumber = note.debit_note_number;
    issueDate = note.debit_date;
    currency = note.currency;
    exchangeRate = String(note.exchange_rate);
    subtotal = subtractDecimal(note.total, note.tax_total);
    taxTotal = decimalText(note.tax_total);
    total = decimalText(note.total);
    if (note.invoice_id) {
      const { data: invoice } = await supabase
        .from("sales_invoices")
        .select("invoice_number")
        .eq("id", note.invoice_id)
        .maybeSingle();
      const { data: submission } = await supabase
        .from("ar_myinvois_submissions")
        .select("lhdn_uuid")
        .eq("source_type", "sales_invoice")
        .eq("source_id", note.invoice_id)
        .eq("status", "valid")
        .maybeSingle();
      originalInvoiceNumber = invoice?.invoice_number ?? null;
      originalInvoiceUuid = submission?.lhdn_uuid ?? null;
    }
    const { data: noteLines } = await supabase.from("sales_debit_note_lines").select("*").eq("debit_note_id", sourceId);
    lines = (noteLines ?? []).map((line) => ({
      description: line.description,
      quantity: "1",
      unitPrice: subtractDecimal(line.amount, line.tax_amount),
      lineNet: subtractDecimal(line.amount, line.tax_amount),
      taxAmount: decimalText(line.tax_amount),
      taxRate: derivedTaxPercent(subtractDecimal(line.amount, line.tax_amount), line.tax_amount),
      classificationCode: defaultClassification ?? "022",
    }));
  }

  const { data: customer } = await supabase.from("customers").select("*").eq("id", customerId).maybeSingle();
  const { data: address } = await supabase
    .from("customer_addresses")
    .select("*")
    .eq("customer_id", customerId)
    .eq("address_type", "billing")
    .maybeSingle();
  if (!customer) throw new Error("Customer not found");

  const mapped: ArMappedDocument = {
    sourceType,
    codeNumber,
    issueDate,
    issueTime: new Date().toISOString().slice(11, 19) + "Z",
    currency,
    exchangeRate,
    subtotal,
    taxTotal,
    total,
    originalInvoiceNumber,
    originalInvoiceUuid,
    supplier: {
      name: company.legal_name,
      tin: company.tin,
      registrationNo: company.registration_no,
      registrationScheme: "BRN",
      sstNo: settings.supplier_sst_no,
      email: settings.supplier_email,
      phone: settings.supplier_phone,
      addressLine1: settings.supplier_address_line1,
      city: settings.supplier_city,
      state: settings.supplier_state,
      postcode: settings.supplier_postcode,
      country: settings.supplier_country,
      msic: settings.supplier_msic,
      activity: settings.supplier_activity,
    },
    buyer: {
      name: customer.name,
      tin: customer.tin,
      registrationNo: customer.registration_no,
      registrationScheme: schemeFor(customer.customer_type, customer.residency),
      sstNo: customer.sst_registration_no,
      email: customer.email,
      phone: customer.phone,
      addressLine1: address?.line1 ?? null,
      city: address?.city ?? null,
      state: address?.state ?? null,
      postcode: address?.postcode ?? null,
      country: address?.country === "MY" ? "MYS" : address?.country ?? null,
    },
    lines,
  };

  const document = mapArDocumentToMyInvois(mapped);
  return { mapped, envelope: buildSubmissionEnvelope(codeNumber, document) };
}
