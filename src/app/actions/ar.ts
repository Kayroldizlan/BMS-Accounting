"use server";

import { revalidatePath } from "next/cache";

import {
  acceptQuotation,
  allocateReceipt,
  cancelReceipt,
  convertQuotation,
  createCreditNote,
  createCustomer,
  createDebitNote,
  createQuotation,
  createReceipt,
  createSalesInvoice,
  createSalesOrder,
  postCreditNote,
  postDebitNote,
  postReceipt,
  postSalesInvoice,
  unallocateReceipt,
} from "@/lib/ar/service";
import { addDays, todayIso } from "@/lib/workspace/format";
import { amountLines, optional, quantityPriceLines, required, runAction } from "@/app/actions/helpers";
import type { ActionState } from "@/components/workspace/action-form";
import { rejectDemoWrite } from "@/lib/demo/request";

export async function createCustomerAction(_state: ActionState, formData: FormData) {
  await rejectDemoWrite();
  return runAction("/app/customers", async (companyId) => {
    await createCustomer({
      companyId,
      code: required(formData, "code"),
      name: required(formData, "name"),
      customerType: (optional(formData, "customerType") as "individual" | "business") ?? "business",
      residency: "local",
      currency: "MYR",
      email: optional(formData, "email") ?? null,
      phone: optional(formData, "phone") ?? null,
      tin: optional(formData, "tin") ?? null,
      registrationNo: optional(formData, "registrationNo") ?? null,
    });
  });
}

export async function createQuotationAction(_state: ActionState, formData: FormData) {
  await rejectDemoWrite();
  return runAction("/app/sales/quotations", async (companyId) => {
    const date = optional(formData, "quotationDate") ?? todayIso();
    await createQuotation({
      companyId,
      customerId: required(formData, "customerId"),
      quotationDate: date,
      expiryDate: optional(formData, "expiryDate") ?? addDays(date, 30),
      priceMode: "exclusive",
      documentDiscount: "0",
      terms: "",
      internalNotes: "",
      lines: quantityPriceLines(formData),
    });
  });
}

export async function acceptQuotationAction(formData: FormData) {
  await rejectDemoWrite();
  const id = required(formData, "id");
  await acceptQuotation(id);
  if (formData.get("convert") === "1") await convertQuotation(id);
  revalidatePath("/app/sales/quotations");
  revalidatePath("/app/sales/orders");
}

export async function convertQuotationAction(formData: FormData) {
  await rejectDemoWrite();
  await convertQuotation(required(formData, "id"));
  revalidatePath("/app/sales/quotations");
  revalidatePath("/app/sales/orders");
}

export async function createOrderAction(_state: ActionState, formData: FormData) {
  await rejectDemoWrite();
  return runAction("/app/sales/orders", async (companyId) => {
    await createSalesOrder({
      companyId,
      customerId: required(formData, "customerId"),
      orderDate: optional(formData, "orderDate") ?? todayIso(),
      lines: quantityPriceLines(formData),
    });
  });
}

export async function createInvoiceAction(_state: ActionState, formData: FormData) {
  await rejectDemoWrite();
  return runAction("/app/sales/invoices", async (companyId) => {
    const date = optional(formData, "invoiceDate") ?? todayIso();
    const classificationCode = optional(formData, "classificationCode") ?? null;
    if (classificationCode && !/^\d{3}$/.test(classificationCode)) throw new Error("Kod klasifikasi mesti tiga digit.");
    await createSalesInvoice({
      companyId,
      customerId: required(formData, "customerId"),
      invoiceDate: date,
      dueDate: optional(formData, "dueDate") ?? addDays(date, 30),
      currency: "MYR",
      exchangeRate: "1",
      priceMode: "exclusive",
      documentDiscount: "0",
      lines: quantityPriceLines(formData).map((line) => ({ ...line, classificationCode })),
    });
  });
}

export async function postInvoiceAction(formData: FormData) {
  await rejectDemoWrite();
  const id = required(formData, "id");
  await postSalesInvoice(id);
  revalidatePath("/app/sales/invoices");
  revalidatePath(`/app/sales/invoices/${id}`);
}

export async function cancelInvoiceAction(formData: FormData) {
  await rejectDemoWrite();
  const { cancelSalesInvoice } = await import("@/lib/ar/service");
  const id = required(formData, "id");
  await cancelSalesInvoice(id);
  revalidatePath("/app/sales/invoices");
  revalidatePath(`/app/sales/invoices/${id}`);
}

export async function fulfilOrderAction(_state: ActionState, formData: FormData) {
  await rejectDemoWrite();
  return runAction("/app/sales/orders", async () => {
    const { fulfilSalesOrder } = await import("@/lib/ar/service");
    const { formValues } = await import("@/app/actions/helpers");
    const lineIds = formValues(formData, "orderLineId");
    const quantities = formValues(formData, "quantity");
    const lines = lineIds.flatMap((orderLineId, index) => {
      const quantity = quantities[index] ?? "";
      if (!orderLineId || !quantity || quantity === "0") return [];
      return [{ orderLineId, quantity }];
    });
    if (lines.length === 0) throw new Error("Sekurang-kurangnya satu kuantiti pemenuhan diperlukan.");
    await fulfilSalesOrder(required(formData, "orderId"), optional(formData, "fulfilmentDate") ?? todayIso(), lines);
  });
}

export async function reverseFulfilmentAction(_state: ActionState, formData: FormData) {
  await rejectDemoWrite();
  return runAction("/app/sales/orders", async () => {
    const { reverseSalesOrderFulfilment } = await import("@/lib/ar/service");
    await reverseSalesOrderFulfilment(
      required(formData, "orderId"),
      required(formData, "id"),
      required(formData, "reason"),
    );
  });
}

export async function createCreditNoteAction(_state: ActionState, formData: FormData) {
  await rejectDemoWrite();
  return runAction("/app/sales/credit-notes", async () => {
    await createCreditNote({
      invoiceId: required(formData, "invoiceId"),
      noteDate: optional(formData, "noteDate") ?? todayIso(),
      lines: amountLines(formData),
    });
  });
}

export async function postCreditNoteAction(_state: ActionState, formData: FormData) {
  return runAction("/app/sales/credit-notes", async () => {
    await postCreditNote(required(formData, "id"));
    revalidatePath("/app/sales/invoices");
  });
}

export async function createDebitNoteAction(_state: ActionState, formData: FormData) {
  await rejectDemoWrite();
  return runAction("/app/sales/debit-notes", async (companyId) => {
    await createDebitNote({
      companyId,
      customerId: required(formData, "customerId"),
      noteDate: optional(formData, "noteDate") ?? todayIso(),
      invoiceId: optional(formData, "invoiceId"),
      lines: amountLines(formData).map((line) => ({
        description: line.description,
        amount: line.amount,
        taxAmount: line.taxAmount,
      })),
    });
  });
}

export async function postDebitNoteAction(formData: FormData) {
  await rejectDemoWrite();
  await postDebitNote(required(formData, "id"));
  revalidatePath("/app/sales/debit-notes");
}

export async function createReceiptAction(_state: ActionState, formData: FormData) {
  await rejectDemoWrite();
  return runAction("/app/receipts", async (companyId) => {
    await createReceipt({
      companyId,
      customerId: required(formData, "customerId"),
      receiptDate: optional(formData, "receiptDate") ?? todayIso(),
      method: (optional(formData, "method") as "cash" | "bank" | "online" | "cheque") ?? "bank",
      amount: required(formData, "amount"),
      currency: "MYR",
      exchangeRate: "1",
    });
  });
}

export async function postReceiptAction(formData: FormData) {
  await rejectDemoWrite();
  await postReceipt(required(formData, "id"));
  revalidatePath("/app/receipts");
}

export async function allocateReceiptAction(_state: ActionState, formData: FormData) {
  await rejectDemoWrite();
  return runAction("/app/receipts", async () => {
    await allocateReceipt(required(formData, "receiptId"), required(formData, "invoiceId"), required(formData, "amount"));
  });
}

export async function unallocateReceiptAction(_state: ActionState, formData: FormData) {
  await rejectDemoWrite();
  return runAction("/app/receipts", async () => {
    await unallocateReceipt(required(formData, "id"));
  });
}

export async function cancelReceiptAction(_state: ActionState, formData: FormData) {
  await rejectDemoWrite();
  return runAction("/app/receipts", async () => {
    await cancelReceipt(required(formData, "id"), required(formData, "reason"));
  });
}
