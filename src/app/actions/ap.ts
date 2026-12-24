"use server";

import { revalidatePath } from "next/cache";

import {
  allocateSupplierPayment,
  approvePurchaseOrder,
  approvePurchaseRequisition,
  convertPurchaseRequisition,
  createGoodsReceipt,
  createPurchaseOrder,
  createPurchaseRequisition,
  createSupplier,
  createSupplierAdjustment,
  createSupplierBill,
  createSupplierPayment,
  postGoodsReceipt,
  postSupplierAdjustment,
  postSupplierBill,
  postSupplierPayment,
  submitPurchaseOrder,
  submitPurchaseRequisition,
} from "@/lib/ap/service";
import { todayIso } from "@/lib/workspace/format";
import { amountLines, formValues, optional, quantityPriceLines, required, runAction } from "@/app/actions/helpers";
import type { ActionState } from "@/components/workspace/action-form";
import { rejectDemoWrite } from "@/lib/demo/request";

export async function createSupplierAction(_state: ActionState, formData: FormData) {
  await rejectDemoWrite();
  return runAction("/app/suppliers", async (companyId) => {
    await createSupplier({
      companyId,
      code: required(formData, "code"),
      registeredName: required(formData, "name"),
      currency: "MYR",
      paymentTermDays: Number(optional(formData, "paymentTermDays") ?? "0"),
      email: optional(formData, "email") ?? null,
      phone: optional(formData, "phone") ?? null,
      tin: optional(formData, "tin") ?? null,
    });
  });
}

export async function createRequisitionAction(_state: ActionState, formData: FormData) {
  await rejectDemoWrite();
  return runAction("/app/purchases/requisitions", async (companyId) => {
    await createPurchaseRequisition({
      companyId,
      requestedDate: optional(formData, "requestedDate") ?? todayIso(),
      description: optional(formData, "requestDescription") ?? null,
      lines: quantityPriceLines(formData).map((line) => ({
        description: line.description,
        quantity: line.quantity,
        estimatedUnitPrice: line.unitPrice,
      })),
    });
  });
}

export async function submitRequisitionAction(formData: FormData) {
  await rejectDemoWrite();
  await submitPurchaseRequisition(required(formData, "id"));
  revalidatePath("/app/purchases/requisitions");
}

export async function approveRequisitionAction(formData: FormData) {
  await rejectDemoWrite();
  await approvePurchaseRequisition(required(formData, "id"), true);
  revalidatePath("/app/purchases/requisitions");
}

export async function convertRequisitionAction(_state: ActionState, formData: FormData) {
  await rejectDemoWrite();
  return runAction("/app/purchases/requisitions", async () => {
    await convertPurchaseRequisition(required(formData, "id"), {
      supplierId: required(formData, "supplierId"),
      orderDate: optional(formData, "orderDate") ?? todayIso(),
      currency: "MYR",
      exchangeRate: "1",
      idempotencyKey: crypto.randomUUID(),
      lines: (() => {
        const lines = formValues(formData, "requisitionLineId").flatMap((requisitionLineId, index) => {
          const quantity = formValues(formData, "quantity")[index] ?? "";
          const unitPrice = formValues(formData, "unitPrice")[index] ?? "";
          const description = formValues(formData, "description")[index] ?? "";
          if (!requisitionLineId || !quantity || quantity === "0") return [];
          if (!description || !unitPrice) throw new Error("Setiap baris penukaran memerlukan keterangan dan harga.");
          return [{
            description,
            quantity,
            unitPrice,
            discountAmount: "0",
            requisitionLineId,
          }];
        });
        if (lines.length === 0) throw new Error("Sekurang-kurangnya satu baris penukaran diperlukan.");
        return lines;
      })(),
    });
  });
}

export async function createPurchaseOrderAction(_state: ActionState, formData: FormData) {
  await rejectDemoWrite();
  return runAction("/app/purchases/orders", async (companyId) => {
    await createPurchaseOrder({
      companyId,
      supplierId: required(formData, "supplierId"),
      orderDate: optional(formData, "orderDate") ?? todayIso(),
      currency: "MYR",
      exchangeRate: "1",
      lines: quantityPriceLines(formData),
    });
  });
}

export async function submitPurchaseOrderAction(formData: FormData) {
  await rejectDemoWrite();
  await submitPurchaseOrder(required(formData, "id"));
  revalidatePath("/app/purchases/orders");
}

export async function approvePurchaseOrderAction(formData: FormData) {
  await rejectDemoWrite();
  await approvePurchaseOrder(required(formData, "id"));
  revalidatePath("/app/purchases/orders");
}

export async function cancelPurchaseOrderAction(_state: ActionState, formData: FormData) {
  await rejectDemoWrite();
  return runAction("/app/purchases/orders", async () => {
    const { cancelPurchaseOrder } = await import("@/lib/ap/service");
    await cancelPurchaseOrder(required(formData, "id"), required(formData, "reason"));
  });
}

export async function createGoodsReceiptAction(_state: ActionState, formData: FormData) {
  await rejectDemoWrite();
  return runAction("/app/purchases/receipts", async () => {
    await createGoodsReceipt({
      purchaseOrderId: required(formData, "purchaseOrderId"),
      receiptDate: optional(formData, "receiptDate") ?? todayIso(),
      deliveryOrderReference: optional(formData, "deliveryOrderReference") ?? null,
      lines: (() => {
        const lines = formValues(formData, "purchaseOrderLineId").flatMap((purchaseOrderLineId, index) => {
          const quantity = formValues(formData, "quantity")[index] ?? "";
          if (!purchaseOrderLineId || !quantity || quantity === "0") return [];
          return [{
            purchaseOrderLineId,
            receivedQuantity: quantity,
            acceptedQuantity: quantity,
            rejectedQuantity: "0",
          }];
        });
        if (lines.length === 0) throw new Error("Sekurang-kurangnya satu baris penerimaan diperlukan.");
        return lines;
      })(),
    });
  });
}

export async function postGoodsReceiptAction(formData: FormData) {
  await rejectDemoWrite();
  await postGoodsReceipt(required(formData, "id"));
  revalidatePath("/app/purchases/receipts");
}

export async function createBillAction(_state: ActionState, formData: FormData) {
  await rejectDemoWrite();
  return runAction("/app/purchases/bills", async (companyId) => {
    const date = optional(formData, "invoiceDate") ?? todayIso();
    await createSupplierBill({
      companyId,
      supplierId: required(formData, "supplierId"),
      supplierInvoiceNumber: required(formData, "supplierInvoiceNumber"),
      invoiceDate: date,
      receivedDate: date,
      dueDate: optional(formData, "dueDate") ?? date,
      currency: "MYR",
      exchangeRate: "1",
      priceMode: "exclusive",
      lines: quantityPriceLines(formData).map((line, index) => ({
        ...line,
        expenseAccountId: formValues(formData, "expenseAccountId")[index] || required(formData, "expenseAccountId"),
      })),
    });
  });
}

export async function postBillAction(formData: FormData) {
  await rejectDemoWrite();
  await postSupplierBill(required(formData, "id"));
  revalidatePath("/app/purchases/bills");
}

export async function createAdjustmentAction(_state: ActionState, formData: FormData) {
  await rejectDemoWrite();
  return runAction("/app/purchases/adjustments", async (companyId) => {
    await createSupplierAdjustment({
      companyId,
      supplierId: required(formData, "supplierId"),
      adjustmentType: (optional(formData, "adjustmentType") as "supplier_credit_note" | "supplier_debit_note") ?? "supplier_credit_note",
      adjustmentDate: optional(formData, "adjustmentDate") ?? todayIso(),
      billId: optional(formData, "billId") ?? null,
      currency: "MYR",
      exchangeRate: "1",
      priceMode: "exclusive",
      lines: amountLines(formData).map((line, index) => ({
        description: line.description,
        amount: line.amount,
        expenseAccountId: formValues(formData, "expenseAccountId")[index] || required(formData, "expenseAccountId"),
      })),
    });
  });
}

export async function postAdjustmentAction(formData: FormData) {
  await rejectDemoWrite();
  await postSupplierAdjustment(required(formData, "id"));
  revalidatePath("/app/purchases/adjustments");
}

export async function createPaymentAction(_state: ActionState, formData: FormData) {
  await rejectDemoWrite();
  return runAction("/app/purchases/payments", async (companyId) => {
    await createSupplierPayment({
      companyId,
      supplierId: required(formData, "supplierId"),
      paymentDate: optional(formData, "paymentDate") ?? todayIso(),
      method: (optional(formData, "method") as "bank_transfer" | "cheque" | "cash" | "online_transfer" | "other") ?? "bank_transfer",
      amount: required(formData, "amount"),
      currency: "MYR",
      exchangeRate: "1",
    });
  });
}

export async function postPaymentAction(formData: FormData) {
  await rejectDemoWrite();
  await postSupplierPayment(required(formData, "id"));
  revalidatePath("/app/purchases/payments");
}

export async function reverseBillAction(_state: ActionState, formData: FormData) {
  await rejectDemoWrite();
  return runAction("/app/purchases/bills", async () => {
    const { reverseSupplierBill } = await import("@/lib/ap/service");
    await reverseSupplierBill(required(formData, "id"), required(formData, "reason"));
  });
}

export async function reversePaymentAction(_state: ActionState, formData: FormData) {
  await rejectDemoWrite();
  return runAction("/app/purchases/payments", async () => {
    const { reverseSupplierPayment } = await import("@/lib/ap/service");
    await reverseSupplierPayment(required(formData, "id"), required(formData, "reason"));
  });
}

export async function reverseGoodsReceiptAction(_state: ActionState, formData: FormData) {
  await rejectDemoWrite();
  return runAction("/app/purchases/receipts", async () => {
    const { reverseGoodsReceipt } = await import("@/lib/ap/service");
    await reverseGoodsReceipt(required(formData, "id"), required(formData, "reason"));
  });
}

export async function reverseAdjustmentAction(_state: ActionState, formData: FormData) {
  await rejectDemoWrite();
  return runAction("/app/purchases/adjustments", async () => {
    const { reverseSupplierAdjustment } = await import("@/lib/ap/service");
    await reverseSupplierAdjustment(required(formData, "id"), required(formData, "reason"));
  });
}

export async function allocateSupplierCreditAction(_state: ActionState, formData: FormData) {
  await rejectDemoWrite();
  return runAction("/app/purchases/adjustments", async () => {
    const { allocateSupplierCredit } = await import("@/lib/ap/service");
    await allocateSupplierCredit(required(formData, "id"), {
      billId: required(formData, "billId"),
      amount: required(formData, "amount"),
      idempotencyKey: crypto.randomUUID(),
    });
  });
}

export async function allocatePaymentAction(_state: ActionState, formData: FormData) {
  await rejectDemoWrite();
  return runAction("/app/purchases/payments", async () => {
    await allocateSupplierPayment(required(formData, "paymentId"), {
      billId: required(formData, "billId"),
      amount: required(formData, "amount"),
    });
  });
}
