import "server-only";

import { createClient } from "@/lib/supabase/server";
import type { z } from "zod";
import type {
  allocationSchema,
  billCreateSchema,
  paymentCreateSchema,
  supplierCreateSchema,
  supplierUpdateSchema,
} from "@/lib/ap/schemas";

async function rpc(name: string, args: Record<string, unknown>) {
  const supabase = await createClient();
  const { data, error } = await supabase.rpc(name, args);
  if (error) throw new Error(error.message);
  return data;
}

export function createSupplier(input: z.infer<typeof supplierCreateSchema>) {
  return rpc("create_supplier", {
    p_company_id: input.companyId,
    p_code: input.code,
    p_registered_name: input.registeredName,
    p_trading_name: input.tradingName ?? null,
    p_registration_no: input.registrationNo ?? null,
    p_tin: input.tin ?? null,
    p_currency: input.currency,
    p_payment_term_days: input.paymentTermDays,
    p_credit_limit: input.creditLimit ?? null,
    p_email: input.email ?? null,
    p_phone: input.phone ?? null,
  });
}

export async function updateSupplier(supplierId: string, input: z.infer<typeof supplierUpdateSchema>) {
  await rpc("update_supplier", {
    p_supplier_id: supplierId,
    p_registered_name: input.registeredName,
    p_email: input.email ?? null,
    p_phone: input.phone ?? null,
    p_credit_limit: input.creditLimit ?? null,
    p_clear_credit_limit: input.creditLimit === null,
  });
  if (input.status) {
    await rpc("set_supplier_status", { p_supplier_id: supplierId, p_status: input.status });
  }
}

export function createSupplierBill(input: z.infer<typeof billCreateSchema>) {
  return rpc("create_supplier_bill", {
    p_company_id: input.companyId,
    p_supplier_id: input.supplierId,
    p_supplier_invoice_number: input.supplierInvoiceNumber,
    p_invoice_date: input.invoiceDate,
    p_received_date: input.receivedDate,
    p_due_date: input.dueDate,
    p_currency: input.currency,
    p_exchange_rate: input.exchangeRate,
    p_price_mode: input.priceMode,
    p_purchase_order_id: input.purchaseOrderId ?? null,
    p_lines: input.lines.map((line) => ({
      description: line.description,
      quantity: line.quantity,
      unit_price: line.unitPrice,
      discount_amount: line.discountAmount,
      tax_code_id: line.taxCodeId ?? null,
      expense_account_id: line.expenseAccountId,
      purchase_order_line_id: line.purchaseOrderLineId ?? null,
      cost_centre: line.costCentre ?? null,
    })),
  });
}

export function postSupplierBill(billId: string, idempotencyKey?: string) {
  return rpc("post_supplier_bill_result", {
    p_bill_id: billId,
    p_idempotency_key: idempotencyKey ?? null,
  });
}

export function createSupplierPayment(input: z.infer<typeof paymentCreateSchema>) {
  return rpc("create_supplier_payment", {
    p_company_id: input.companyId,
    p_supplier_id: input.supplierId,
    p_payment_date: input.paymentDate,
    p_method: input.method,
    p_amount: input.amount,
    p_currency: input.currency,
    p_exchange_rate: input.exchangeRate,
    p_bank_account_id: input.bankAccountId ?? null,
  });
}

export function postSupplierPayment(paymentId: string, idempotencyKey?: string) {
  return rpc("post_supplier_payment_result", {
    p_payment_id: paymentId,
    p_idempotency_key: idempotencyKey ?? null,
  });
}

export function allocateSupplierPayment(paymentId: string, input: z.infer<typeof allocationSchema>) {
  return rpc("allocate_supplier_payment_result", {
    p_payment_id: paymentId,
    p_bill_id: input.billId,
    p_amount: input.amount,
    p_idempotency_key: input.idempotencyKey ?? null,
  });
}

export function supplierStatement(companyId: string, supplierId: string, from: string, to: string) {
  return rpc("supplier_statement", {
    p_company_id: companyId,
    p_supplier_id: supplierId,
    p_from: from,
    p_to: to,
  });
}

export function apAging(companyId: string, asOf: string) {
  return rpc("ap_aging", { p_company_id: companyId, p_as_of: asOf });
}
