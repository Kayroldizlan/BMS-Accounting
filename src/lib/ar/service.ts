import "server-only";

import { createReadClient } from "@/lib/supabase/read";
import type { z } from "zod";
import type {
  customerCreateSchema,
  customerUpdateSchema,
  invoiceCreateSchema,
  noteCreateSchema,
  orderCreateSchema,
  quotationCreateSchema,
  receiptCreateSchema,
} from "@/lib/ar/schemas";

async function rpc(name: string, args: Record<string, unknown>) {
  const supabase = await createReadClient();
  const { data, error } = await supabase.rpc(name, args);
  if (error) throw new Error(error.message);
  return data;
}

function lines(input: z.infer<typeof quotationCreateSchema>["lines"]) {
  return input.map((line) => ({
    description: line.description,
    quantity: line.quantity,
    unit_price: line.unitPrice,
    discount_amount: line.discountAmount,
    tax_code_id: line.taxCodeId ?? null,
    classification_code: line.classificationCode ?? null,
  }));
}

export function createCustomer(input: z.infer<typeof customerCreateSchema>) {
  return rpc("create_customer", {
    p_company_id: input.companyId,
    p_code: input.code,
    p_name: input.name,
    p_customer_type: input.customerType,
    p_residency: input.residency,
    p_tin: input.tin ?? null,
    p_currency: input.currency,
    p_registration_no: input.registrationNo ?? null,
    p_sst_registration_no: input.sstRegistrationNo ?? null,
    p_email: input.email ?? null,
    p_phone: input.phone ?? null,
    p_payment_term_id: input.paymentTermId ?? null,
    p_tax_code_id: input.taxCodeId ?? null,
    p_credit_limit: input.creditLimit ?? null,
  });
}

export async function updateCustomer(customerId: string, input: z.infer<typeof customerUpdateSchema>) {
  await rpc("update_customer", {
    p_customer_id: customerId,
    p_name: input.name,
    p_email: input.email ?? null,
    p_phone: input.phone ?? null,
    p_tin: input.tin ?? null,
    p_credit_limit: input.creditLimit ?? null,
    p_clear_credit_limit: input.creditLimit === null,
  });
  if (input.status) {
    await rpc("set_customer_status", { p_customer_id: customerId, p_status: input.status });
  }
}

export function createQuotation(input: z.infer<typeof quotationCreateSchema>) {
  return rpc("create_sales_quotation", {
    p_company_id: input.companyId,
    p_customer_id: input.customerId,
    p_quotation_date: input.quotationDate,
    p_expiry_date: input.expiryDate,
    p_price_mode: input.priceMode,
    p_document_discount: input.documentDiscount,
    p_lines: lines(input.lines),
    p_terms: input.terms,
    p_internal_notes: input.internalNotes,
  });
}

export function acceptQuotation(quotationId: string) {
  return rpc("accept_quotation", { p_quotation_id: quotationId });
}

export function convertQuotation(quotationId: string) {
  return rpc("convert_quotation_to_order", { p_quotation_id: quotationId });
}

export function createSalesOrder(input: z.infer<typeof orderCreateSchema>) {
  return rpc("create_sales_order", {
    p_company_id: input.companyId,
    p_customer_id: input.customerId,
    p_order_date: input.orderDate,
    p_lines: lines(input.lines),
  });
}

export function createSalesInvoice(input: z.infer<typeof invoiceCreateSchema>) {
  if (input.salesOrderId && input.quantities) {
    return rpc("create_invoice_from_order", {
      p_order_id: input.salesOrderId,
      p_invoice_date: input.invoiceDate,
      p_quantities: input.quantities.map((item) => ({
        order_line_id: item.orderLineId,
        quantity: item.quantity,
      })),
    });
  }
  return rpc("create_sales_invoice", {
    p_company_id: input.companyId,
    p_customer_id: input.customerId,
    p_invoice_date: input.invoiceDate,
    p_due_date: input.dueDate,
    p_currency: input.currency,
    p_exchange_rate: input.exchangeRate,
    p_price_mode: input.priceMode,
    p_document_discount: input.documentDiscount,
    p_lines: lines(input.lines),
  });
}

export function postSalesInvoice(invoiceId: string, creditOverride = false, overrideReason?: string) {
  return rpc("post_sales_invoice", {
    p_invoice_id: invoiceId,
    p_credit_override: creditOverride,
    p_override_reason: overrideReason ?? null,
  });
}

export function fulfilSalesOrder(
  orderId: string,
  fulfilmentDate: string,
  lines: Array<{ orderLineId: string; quantity: string }>,
  idempotencyKey?: string,
) {
  return rpc("fulfil_sales_order_result", {
    p_order_id: orderId,
    p_fulfilment_date: fulfilmentDate,
    p_lines: lines.map((line) => ({ order_line_id: line.orderLineId, quantity: line.quantity })),
    p_idempotency_key: idempotencyKey ?? null,
  });
}

export function reverseSalesOrderFulfilment(orderId: string, fulfilmentId: string, reason: string) {
  return rpc("reverse_sales_order_fulfilment_result", {
    p_order_id: orderId,
    p_fulfilment_id: fulfilmentId,
    p_reason: reason,
  });
}

export function cancelSalesInvoice(invoiceId: string) {
  return rpc("cancel_sales_invoice", { p_invoice_id: invoiceId });
}

export function createCreditNote(input: z.infer<typeof noteCreateSchema>) {
  if (!input.invoiceId) throw new Error("Credit note requires an invoice");
  return rpc("create_credit_note", {
    p_invoice_id: input.invoiceId,
    p_credit_date: input.noteDate,
    p_lines: input.lines.map((line) => ({
      description: line.description,
      quantity: line.quantity ?? "1",
      amount: line.amount,
      tax_amount: line.taxAmount,
      invoice_line_id: line.invoiceLineId ?? null,
    })),
  });
}

export function postCreditNote(id: string) {
  return rpc("post_credit_note", { p_credit_note_id: id });
}

export function createDebitNote(input: z.infer<typeof noteCreateSchema>) {
  if (!input.companyId || !input.customerId) throw new Error("Debit note requires a company and customer");
  return rpc("create_debit_note", {
    p_company_id: input.companyId,
    p_customer_id: input.customerId,
    p_debit_date: input.noteDate,
    p_invoice_id: input.invoiceId ?? null,
    p_lines: input.lines.map((line) => ({
      description: line.description,
      amount: line.amount,
      tax_amount: line.taxAmount,
    })),
  });
}

export function postDebitNote(id: string, creditOverride = false, overrideReason?: string) {
  return rpc("post_debit_note", {
    p_debit_note_id: id,
    p_credit_override: creditOverride,
    p_override_reason: overrideReason ?? null,
  });
}

export function createReceipt(input: z.infer<typeof receiptCreateSchema>) {
  return rpc("create_customer_receipt", {
    p_company_id: input.companyId,
    p_customer_id: input.customerId,
    p_receipt_date: input.receiptDate,
    p_method: input.method,
    p_amount: input.amount,
    p_currency: input.currency,
    p_exchange_rate: input.exchangeRate,
  });
}

export function postReceipt(id: string) {
  return rpc("post_customer_receipt", { p_receipt_id: id });
}

export function allocateReceipt(receiptId: string, invoiceId: string, amount: string) {
  return rpc("allocate_customer_receipt", {
    p_receipt_id: receiptId,
    p_invoice_id: invoiceId,
    p_amount: amount,
  });
}

export function unallocateReceipt(allocationId: string) {
  return rpc("unallocate_customer_receipt", { p_allocation_id: allocationId });
}

export function cancelReceipt(receiptId: string, reason: string) {
  return rpc("cancel_customer_receipt", { p_receipt_id: receiptId, p_reason: reason });
}

export function customerStatement(companyId: string, customerId: string, from: string, to: string) {
  return rpc("customer_statement", {
    p_company_id: companyId,
    p_customer_id: customerId,
    p_from: from,
    p_to: to,
  });
}

export function arAging(companyId: string, asOf: string) {
  return rpc("ar_aging", { p_company_id: companyId, p_as_of: asOf });
}

export function queueMyInvois(companyId: string, sourceType: string, sourceId: string, environment: string) {
  return rpc("queue_myinvois_submission", {
    p_company_id: companyId,
    p_source_type: sourceType,
    p_source_id: sourceId,
    p_environment: environment,
  });
}

export async function updateMyInvoisCompanyProfile(companyId: string, profile: Record<string, string | undefined>) {
  await rpc("update_myinvois_company_profile", { p_company_id: companyId, p_profile: profile });
}

export async function updateMyInvoisCustomerProfile(customerId: string, profile: Record<string, string | undefined>) {
  await rpc("update_myinvois_customer_profile", { p_customer_id: customerId, p_profile: profile });
}
