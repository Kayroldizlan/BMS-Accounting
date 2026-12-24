"use server";

import { revalidatePath } from "next/cache";

import {
  addBankStatementLine,
  createCashSale,
  createCashTransfer,
  createEquityEvent,
  createExpense,
  createFixedAsset,
  createProduct,
  matchBankStatementLine,
  postAssetDepreciation,
  postCashSale,
  postCashTransfer,
  postDailyClosing,
  postEquityEvent,
  postExpense,
  postFixedAsset,
  postStockMovement,
} from "@/lib/ops/service";
import { todayIso } from "@/lib/workspace/format";
import { optional, required, runAction } from "@/app/actions/helpers";
import type { ActionState } from "@/components/workspace/action-form";
import { rejectDemoWrite } from "@/lib/demo/request";

export async function createProductAction(_state: ActionState, formData: FormData) {
  await rejectDemoWrite();
  return runAction("/app/inventory/products", async (companyId) => {
    await createProduct({
      companyId,
      sku: required(formData, "sku"),
      name: required(formData, "name"),
      productType: (optional(formData, "productType") as "goods" | "service") ?? "goods",
      salePrice: optional(formData, "salePrice") ?? "0",
      costPrice: optional(formData, "costPrice") ?? "0",
      trackStock: formData.get("trackStock") === "1",
    });
  });
}

export async function postStockAction(_state: ActionState, formData: FormData) {
  await rejectDemoWrite();
  return runAction("/app/inventory/stock", async (companyId) => {
    await postStockMovement({
      companyId,
      productId: required(formData, "productId"),
      date: optional(formData, "date") ?? todayIso(),
      movementType: required(formData, "movementType"),
      quantity: required(formData, "quantity"),
      unitCost: optional(formData, "unitCost") ?? "0",
      reference: optional(formData, "reference"),
    });
  });
}

export async function createCashSaleAction(_state: ActionState, formData: FormData) {
  await rejectDemoWrite();
  return runAction("/app/sales/cash", async (companyId) => {
    const id = await createCashSale({
      companyId,
      date: optional(formData, "date") ?? todayIso(),
      method: optional(formData, "method") ?? "cash",
      description: required(formData, "description"),
      amount: required(formData, "amount"),
      productId: optional(formData, "productId"),
      quantity: optional(formData, "quantity"),
    });
    await postCashSale(String(id));
  });
}

export async function createExpenseAction(_state: ActionState, formData: FormData) {
  await rejectDemoWrite();
  const kind = (optional(formData, "documentKind") as "expense" | "voucher") ?? "expense";
  return runAction(kind === "voucher" ? "/app/vouchers" : "/app/expenses", async (companyId) => {
    const id = await createExpense({
      companyId,
      date: optional(formData, "date") ?? todayIso(),
      payee: required(formData, "payee"),
      description: required(formData, "description"),
      amount: required(formData, "amount"),
      method: optional(formData, "method") ?? "cash",
      expenseAccountId: required(formData, "expenseAccountId"),
      documentKind: kind,
    });
    if (formData.get("post") === "1") await postExpense(String(id));
  });
}

export async function postExpenseAction(formData: FormData) {
  await rejectDemoWrite();
  await postExpense(required(formData, "id"));
  revalidatePath("/app/expenses");
  revalidatePath("/app/vouchers");
}

export async function createTransferAction(_state: ActionState, formData: FormData) {
  await rejectDemoWrite();
  return runAction("/app/transfers", async (companyId) => {
    const id = await createCashTransfer({
      companyId,
      date: optional(formData, "date") ?? todayIso(),
      fromAccountId: required(formData, "fromAccountId"),
      toAccountId: required(formData, "toAccountId"),
      amount: required(formData, "amount"),
      description: optional(formData, "description") ?? "Pindahan",
    });
    await postCashTransfer(String(id));
  });
}

export async function createEquityAction(_state: ActionState, formData: FormData) {
  await rejectDemoWrite();
  return runAction("/app/equity", async (companyId) => {
    const id = await createEquityEvent({
      companyId,
      date: optional(formData, "date") ?? todayIso(),
      eventType: required(formData, "eventType"),
      amount: required(formData, "amount"),
      method: optional(formData, "method") ?? "bank",
      description: required(formData, "description"),
    });
    await postEquityEvent(String(id));
  });
}

export async function createAssetAction(_state: ActionState, formData: FormData) {
  await rejectDemoWrite();
  return runAction("/app/assets", async (companyId) => {
    const id = await createFixedAsset({
      companyId,
      code: required(formData, "code"),
      name: required(formData, "name"),
      acquiredOn: optional(formData, "acquiredOn") ?? todayIso(),
      cost: required(formData, "cost"),
      residual: optional(formData, "residual") ?? "0",
      lifeMonths: Number(optional(formData, "lifeMonths") ?? "60"),
    });
    if (formData.get("post") === "1") {
      await postFixedAsset(String(id), optional(formData, "method") ?? "bank");
    }
  });
}

export async function depreciateAssetAction(_state: ActionState, formData: FormData) {
  await rejectDemoWrite();
  return runAction("/app/assets", async () => {
    await postAssetDepreciation(required(formData, "id"), optional(formData, "date") ?? todayIso(), required(formData, "amount"));
  });
}

export async function dailyCloseAction(_state: ActionState, formData: FormData) {
  await rejectDemoWrite();
  return runAction("/app/daily-close", async (companyId) => {
    await postDailyClosing(
      companyId,
      optional(formData, "date") ?? todayIso(),
      required(formData, "counted"),
      optional(formData, "notes") ?? "",
    );
  });
}

export async function addStatementLineAction(_state: ActionState, formData: FormData) {
  await rejectDemoWrite();
  return runAction("/app/reconciliation", async (companyId) => {
    await addBankStatementLine({
      companyId,
      accountId: required(formData, "accountId"),
      date: optional(formData, "date") ?? todayIso(),
      description: required(formData, "description"),
      amount: required(formData, "amount"),
    });
  });
}

export async function matchStatementLineAction(_state: ActionState, formData: FormData) {
  await rejectDemoWrite();
  return runAction("/app/reconciliation", async () => {
    await matchBankStatementLine(required(formData, "lineId"), required(formData, "journalLineId"));
  });
}
