"use server";

import { revalidatePath } from "next/cache";

import {
  addBankStatementLine,
  recordCashSale,
  recordCashTransfer,
  recordEquityEvent,
  createExpense,
  createFixedAsset,
  createProduct,
  matchBankStatementLine,
  postAssetDepreciation,
  postDailyClosing,
  postExpense,
  postFixedAsset,
  postStockMovement,
  unmatchBankStatementLine,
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
      unitCost: optional(formData, "unitCost"),
      reference: optional(formData, "reference"),
    });
  });
}

export async function createCashSaleAction(_state: ActionState, formData: FormData) {
  await rejectDemoWrite();
  return runAction("/app/sales/cash", async (companyId) => {
    await recordCashSale({
      companyId,
      date: optional(formData, "date") ?? todayIso(),
      method: optional(formData, "method") ?? "cash",
      description: required(formData, "description"),
      amount: required(formData, "amount"),
      productId: optional(formData, "productId"),
      quantity: optional(formData, "quantity"),
    });
  });
}

export async function createExpenseAction(_state: ActionState, formData: FormData) {
  await rejectDemoWrite();
  const kind = (optional(formData, "documentKind") as "expense" | "voucher") ?? "expense";
  return runAction(kind === "voucher" ? "/app/vouchers" : "/app/expenses", async (companyId) => {
    await createExpense({
      companyId,
      date: optional(formData, "date") ?? todayIso(),
      payee: required(formData, "payee"),
      description: required(formData, "description"),
      amount: required(formData, "amount"),
      method: optional(formData, "method") ?? "cash",
      expenseAccountId: required(formData, "expenseAccountId"),
      documentKind: kind,
      post: formData.get("post") === "1",
    });
  });
}

export async function postExpenseAction(_state: ActionState, formData: FormData) {
  return runAction("/app/expenses", async () => {
    await postExpense(required(formData, "id"));
    revalidatePath("/app/vouchers");
  });
}

export async function postAssetAction(_state: ActionState, formData: FormData) {
  return runAction("/app/assets", async () => {
    await postFixedAsset(required(formData, "assetId"), optional(formData, "postMethod") ?? "bank");
  });
}

export async function createTransferAction(_state: ActionState, formData: FormData) {
  await rejectDemoWrite();
  return runAction("/app/transfers", async (companyId) => {
    await recordCashTransfer({
      companyId,
      date: optional(formData, "date") ?? todayIso(),
      fromAccountId: required(formData, "fromAccountId"),
      toAccountId: required(formData, "toAccountId"),
      amount: required(formData, "amount"),
      description: optional(formData, "description") ?? "Pindahan",
    });
  });
}

export async function createEquityAction(_state: ActionState, formData: FormData) {
  await rejectDemoWrite();
  return runAction("/app/equity", async (companyId) => {
    await recordEquityEvent({
      companyId,
      date: optional(formData, "date") ?? todayIso(),
      eventType: required(formData, "eventType"),
      amount: required(formData, "amount"),
      method: optional(formData, "method") ?? "bank",
      description: required(formData, "description"),
    });
  });
}

export async function createAssetAction(_state: ActionState, formData: FormData) {
  await rejectDemoWrite();
  return runAction("/app/assets", async (companyId) => {
    await createFixedAsset({
      companyId,
      code: required(formData, "code"),
      name: required(formData, "name"),
      acquiredOn: optional(formData, "acquiredOn") ?? todayIso(),
      cost: required(formData, "cost"),
      residual: optional(formData, "residual") ?? "0",
      lifeMonths: Number(optional(formData, "lifeMonths") ?? "60"),
      postMethod: formData.get("post") === "1" ? optional(formData, "method") ?? "bank" : undefined,
    });
  });
}

export async function depreciateAssetAction(_state: ActionState, formData: FormData) {
  await rejectDemoWrite();
  return runAction("/app/assets", async () => {
    await postAssetDepreciation(
      required(formData, "depreciationAssetId"),
      optional(formData, "depreciationDate") ?? todayIso(),
      required(formData, "depreciationAmount"),
    );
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

export async function unmatchStatementLineAction(_state: ActionState, formData: FormData) {
  return runAction("/app/reconciliation", async () => {
    await unmatchBankStatementLine(required(formData, "id"));
  });
}
