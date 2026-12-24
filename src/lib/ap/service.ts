import "server-only";

import { createReadClient } from "@/lib/supabase/read";
import type { z } from "zod";
import type {
  adjustmentCreateSchema,
  allocationSchema,
  billCreateSchema,
  convertRequisitionSchema,
  creditAllocationSchema,
  goodsReceiptCreateSchema,
  openingImportSchema,
  paymentCreateSchema,
  purchaseOrderCreateSchema,
  purchaseOrderUpdateSchema,
  requisitionCreateSchema,
  requisitionUpdateSchema,
  supplierCreateSchema,
  supplierUpdateSchema,
} from "@/lib/ap/schemas";

async function rpc(name: string, args: Record<string, unknown>) {
  const supabase = await createReadClient();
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

export function postSupplierBill(billId: string, idempotencyKey?: string, creditOverride?: boolean, overrideReason?: string) {
  return rpc("post_supplier_bill_result", {
    p_bill_id: billId,
    p_idempotency_key: idempotencyKey ?? null,
    p_credit_override: creditOverride ?? false,
    p_override_reason: overrideReason ?? null,
  });
}

export function reverseSupplierBill(billId: string, reason: string, idempotencyKey?: string) {
  return rpc("reverse_supplier_bill_result", {
    p_bill_id: billId,
    p_reason: reason,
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

export function supplierStatement(companyId: string, supplierId: string, from: string, to: string, asOf?: string) {
  return rpc("supplier_statement", {
    p_company_id: companyId,
    p_supplier_id: supplierId,
    p_from: from,
    p_to: to,
    p_as_of: asOf ?? to,
  });
}

export function supplierStatementSummary(companyId: string, supplierId: string, from: string, to: string, asOf?: string) {
  return rpc("supplier_statement_summary", {
    p_company_id: companyId,
    p_supplier_id: supplierId,
    p_from: from,
    p_to: to,
    p_as_of: asOf ?? to,
  });
}

export function apAging(companyId: string, asOf: string) {
  return rpc("ap_aging", { p_company_id: companyId, p_as_of: asOf });
}

export function apAgingDetail(companyId: string, asOf: string) {
  return rpc("ap_aging_detail", { p_company_id: companyId, p_as_of: asOf });
}

export function apReconciliation(companyId: string, asOf: string) {
  return rpc("ap_reconciliation", { p_company_id: companyId, p_as_of: asOf });
}

function requisitionLines(lines: z.infer<typeof requisitionCreateSchema>["lines"]) {
  return lines.map((line) => ({
    description: line.description,
    quantity: line.quantity,
    estimated_unit_price: line.estimatedUnitPrice,
    unit_of_measure: line.unitOfMeasure ?? "unit",
  }));
}

export function createPurchaseRequisition(input: z.infer<typeof requisitionCreateSchema>) {
  return rpc("create_purchase_requisition", {
    p_company_id: input.companyId,
    p_requested_date: input.requestedDate,
    p_lines: requisitionLines(input.lines),
    p_department: input.department ?? null,
    p_required_date: input.requiredDate ?? null,
    p_description: input.description ?? null,
    p_cost_centre: input.costCentre ?? null,
  });
}

export function updatePurchaseRequisition(id: string, input: z.infer<typeof requisitionUpdateSchema>) {
  return rpc("update_purchase_requisition", {
    p_requisition_id: id,
    p_lines: requisitionLines(input.lines),
    p_description: input.description ?? null,
  });
}

export function submitPurchaseRequisition(id: string) {
  return rpc("submit_purchase_requisition", { p_requisition_id: id });
}

export function approvePurchaseRequisition(id: string, approve: boolean, reason?: string | null) {
  return rpc("approve_purchase_requisition", {
    p_requisition_id: id,
    p_approve: approve,
    p_reason: reason ?? null,
  });
}

export function convertPurchaseRequisition(id: string, input: z.infer<typeof convertRequisitionSchema>) {
  return rpc("convert_purchase_requisition_result", {
    p_requisition_id: id,
    p_supplier_id: input.supplierId,
    p_order_date: input.orderDate,
    p_lines: input.lines.map((line) => ({
      description: line.description,
      quantity: line.quantity,
      unit_price: line.unitPrice,
      discount_amount: line.discountAmount,
      requisition_line_id: line.requisitionLineId ?? null,
    })),
    p_idempotency_key: input.idempotencyKey,
    p_currency: input.currency,
    p_exchange_rate: input.exchangeRate,
  });
}

export function createPurchaseOrder(input: z.infer<typeof purchaseOrderCreateSchema>) {
  return rpc("create_purchase_order", {
    p_company_id: input.companyId,
    p_supplier_id: input.supplierId,
    p_order_date: input.orderDate,
    p_lines: input.lines.map((line) => ({
      description: line.description,
      quantity: line.quantity,
      unit_price: line.unitPrice,
      discount_amount: line.discountAmount,
      requisition_line_id: line.requisitionLineId ?? null,
    })),
    p_currency: input.currency,
    p_exchange_rate: input.exchangeRate,
    p_requisition_id: input.requisitionId ?? null,
    p_idempotency_key: input.idempotencyKey ?? null,
  });
}

export function updatePurchaseOrder(id: string, input: z.infer<typeof purchaseOrderUpdateSchema>) {
  return rpc("update_purchase_order", {
    p_purchase_order_id: id,
    p_lines: input.lines.map((line) => ({
      description: line.description,
      quantity: line.quantity,
      unit_price: line.unitPrice,
      discount_amount: line.discountAmount,
    })),
  });
}

export function submitPurchaseOrder(id: string) {
  return rpc("submit_purchase_order", { p_purchase_order_id: id });
}

export function approvePurchaseOrder(id: string) {
  return rpc("approve_purchase_order", { p_purchase_order_id: id });
}

export function cancelPurchaseOrder(id: string, reason: string) {
  return rpc("cancel_purchase_order", { p_purchase_order_id: id, p_reason: reason });
}

export function createGoodsReceipt(input: z.infer<typeof goodsReceiptCreateSchema>) {
  return rpc("create_goods_received_note", {
    p_purchase_order_id: input.purchaseOrderId,
    p_receipt_date: input.receiptDate,
    p_lines: input.lines.map((line) => ({
      purchase_order_line_id: line.purchaseOrderLineId,
      received_quantity: line.receivedQuantity,
      accepted_quantity: line.acceptedQuantity,
      rejected_quantity: line.rejectedQuantity,
      rejection_reason: line.rejectionReason ?? null,
    })),
    p_delivery_order_reference: input.deliveryOrderReference ?? null,
  });
}

export function postGoodsReceipt(id: string, idempotencyKey?: string) {
  return rpc("post_goods_received_note_result", { p_grn_id: id, p_idempotency_key: idempotencyKey ?? null });
}

export function reverseGoodsReceipt(id: string, reason: string) {
  return rpc("reverse_goods_received_note_result", { p_grn_id: id, p_reason: reason });
}

export function createSupplierAdjustment(input: z.infer<typeof adjustmentCreateSchema>) {
  return rpc("create_supplier_adjustment", {
    p_company_id: input.companyId,
    p_supplier_id: input.supplierId,
    p_adjustment_type: input.adjustmentType,
    p_adjustment_date: input.adjustmentDate,
    p_lines: input.lines.map((line) => ({
      description: line.description,
      amount: line.amount,
      tax_amount: line.taxAmount ?? null,
      tax_code_id: line.taxCodeId ?? null,
      expense_account_id: line.expenseAccountId,
    })),
    p_bill_id: input.billId ?? null,
    p_currency: input.currency,
    p_exchange_rate: input.exchangeRate,
    p_price_mode: input.priceMode,
  });
}

export function postSupplierAdjustment(id: string, idempotencyKey?: string) {
  return rpc("post_supplier_adjustment_result", { p_adjustment_id: id, p_idempotency_key: idempotencyKey ?? null });
}

export function reverseSupplierAdjustment(id: string, reason: string, idempotencyKey?: string) {
  return rpc("reverse_supplier_adjustment_result", {
    p_adjustment_id: id,
    p_reason: reason,
    p_idempotency_key: idempotencyKey ?? null,
  });
}

export function allocateSupplierCredit(id: string, input: z.infer<typeof creditAllocationSchema>) {
  return rpc("allocate_supplier_credit_result", {
    p_credit_note_id: id,
    p_bill_id: input.billId,
    p_amount: input.amount,
    p_idempotency_key: input.idempotencyKey ?? null,
  });
}

export function importSupplierOpenings(input: z.infer<typeof openingImportSchema>) {
  return rpc("import_supplier_opening_balances", {
    p_company_id: input.companyId,
    p_fiscal_year_id: input.fiscalYearId,
    p_opening_date: input.openingDate,
    p_source_reference: input.sourceReference,
    p_items: input.items.map((item) => ({
      supplier_id: item.supplierId,
      document_reference: item.documentReference ?? null,
      document_date: item.documentDate ?? null,
      due_date: item.dueDate ?? null,
      currency: item.currency,
      exchange_rate: item.exchangeRate,
      amount: item.amount,
    })),
  });
}

export function postSupplierOpenings(id: string) {
  return rpc("post_supplier_opening_balances_result", { p_batch_id: id });
}

export function reverseSupplierOpenings(id: string, reason: string) {
  return rpc("reverse_supplier_opening_balances_result", { p_batch_id: id, p_reason: reason });
}

export function unallocateSupplierPayment(allocationId: string) {
  return rpc("unallocate_supplier_payment_result", { p_allocation_id: allocationId });
}

export function reverseSupplierPayment(id: string, reason: string) {
  return rpc("reverse_supplier_payment_result", { p_payment_id: id, p_reason: reason });
}
