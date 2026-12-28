import "server-only";

import { createReadClient } from "@/lib/supabase/read";

async function rpc(name: string, args: Record<string, unknown>) {
  const supabase = await createReadClient();
  const { data, error } = await supabase.rpc(name, args);
  if (error) throw new Error(error.message);
  return data;
}

export function ensureDefaultChart(companyId: string) {
  return rpc("ensure_default_chart", { p_company_id: companyId });
}

export function createProduct(input: {
  companyId: string;
  sku: string;
  name: string;
  productType: "goods" | "service";
  salePrice: string;
  costPrice: string;
  trackStock: boolean;
}) {
  return rpc("create_product", {
    p_company_id: input.companyId,
    p_sku: input.sku,
    p_name: input.name,
    p_product_type: input.productType,
    p_sale_price: input.salePrice,
    p_cost_price: input.costPrice,
    p_track_stock: input.trackStock,
  });
}

export function postStockMovement(input: {
  companyId: string;
  productId: string;
  date: string;
  movementType: string;
  quantity: string;
  unitCost?: string;
  reference?: string;
}) {
  return rpc("post_stock_movement", {
    p_company_id: input.companyId,
    p_product_id: input.productId,
    p_date: input.date,
    p_movement_type: input.movementType,
    p_quantity: input.quantity,
    p_unit_cost: input.unitCost ?? null,
    p_reference: input.reference ?? null,
  });
}

export function recordCashSale(input: {
  companyId: string;
  date: string;
  method: string;
  description: string;
  amount: string;
  productId?: string;
  quantity?: string;
}) {
  return rpc("record_cash_sale", {
    p_company_id: input.companyId,
    p_date: input.date,
    p_method: input.method,
    p_description: input.description,
    p_amount: input.amount,
    p_product_id: input.productId ?? null,
    p_quantity: input.quantity ?? null,
  });
}

export function createExpense(input: {
  companyId: string;
  date: string;
  payee: string;
  description: string;
  amount: string;
  method: string;
  expenseAccountId: string;
  documentKind: "expense" | "voucher";
  post?: boolean;
}) {
  return rpc(input.post ? "record_expense" : "create_expense", {
    p_company_id: input.companyId,
    p_date: input.date,
    p_payee: input.payee,
    p_description: input.description,
    p_amount: input.amount,
    p_method: input.method,
    p_expense_account_id: input.expenseAccountId,
    p_document_kind: input.documentKind,
  });
}

export function postExpense(id: string) {
  return rpc("post_expense", { p_expense_id: id });
}

export function recordCashTransfer(input: {
  companyId: string;
  date: string;
  fromAccountId: string;
  toAccountId: string;
  amount: string;
  description: string;
}) {
  return rpc("record_cash_transfer", {
    p_company_id: input.companyId,
    p_date: input.date,
    p_from: input.fromAccountId,
    p_to: input.toAccountId,
    p_amount: input.amount,
    p_description: input.description,
  });
}

export function recordEquityEvent(input: {
  companyId: string;
  date: string;
  eventType: string;
  amount: string;
  method: string;
  description: string;
}) {
  return rpc("record_equity_event", {
    p_company_id: input.companyId,
    p_date: input.date,
    p_event_type: input.eventType,
    p_amount: input.amount,
    p_method: input.method,
    p_description: input.description,
  });
}

export function createFixedAsset(input: {
  companyId: string;
  code: string;
  name: string;
  acquiredOn: string;
  cost: string;
  residual: string;
  lifeMonths: number;
  postMethod?: string;
}) {
  return rpc(input.postMethod ? "record_fixed_asset" : "create_fixed_asset", {
    ...(input.postMethod ? { p_method: input.postMethod } : {}),
    p_company_id: input.companyId,
    p_code: input.code,
    p_name: input.name,
    p_acquired_on: input.acquiredOn,
    p_cost: input.cost,
    p_residual: input.residual,
    p_life_months: input.lifeMonths,
  });
}

export function postFixedAsset(id: string, method: string) {
  return rpc("post_fixed_asset", { p_asset_id: id, p_method: method });
}

export function postAssetDepreciation(id: string, date: string, amount: string) {
  return rpc("post_asset_depreciation", { p_asset_id: id, p_date: date, p_amount: amount });
}

export function postDailyClosing(companyId: string, date: string, counted: string, notes: string) {
  return rpc("post_daily_closing", {
    p_company_id: companyId,
    p_date: date,
    p_counted: counted,
    p_notes: notes,
  });
}

export function addBankStatementLine(input: {
  companyId: string;
  accountId: string;
  date: string;
  description: string;
  amount: string;
}) {
  return rpc("add_bank_statement_line", {
    p_company_id: input.companyId,
    p_account_id: input.accountId,
    p_date: input.date,
    p_description: input.description,
    p_amount: input.amount,
  });
}

export function matchBankStatementLine(lineId: string, journalLineId: string) {
  return rpc("match_bank_statement_line", {
    p_line_id: lineId,
    p_journal_line_id: journalLineId,
  });
}

export function unmatchBankStatementLine(lineId: string) {
  return rpc("unmatch_bank_statement_line", { p_line_id: lineId });
}

export function correctDocument(input: {
  type: string;
  id: string;
  action: "cancel" | "reverse";
  date: string;
  reason: string;
}) {
  return rpc("correct_document", {
    p_document_type: input.type,
    p_document_id: input.id,
    p_action: input.action,
    p_effective_date: input.date,
    p_reason: input.reason,
  });
}

export function profitAndLoss(companyId: string, from: string, to: string) {
  return rpc("profit_and_loss", { p_company_id: companyId, p_from: from, p_to: to });
}

export function balanceSheet(companyId: string, asOf: string) {
  return rpc("balance_sheet", { p_company_id: companyId, p_as_of: asOf });
}

export function cashFlowStatement(companyId: string, from: string, to: string) {
  return rpc("cash_flow_statement", { p_company_id: companyId, p_from: from, p_to: to });
}
