"use server";

import { revalidatePath } from "next/cache";

import {
  cancelDraftJournal,
  closeFiscalPeriod,
  createDraftJournal,
  createFiscalYear,
  lockFiscalPeriod,
  postJournal,
  postOpeningBalances,
  reopenFiscalPeriod,
  reverseJournal,
  unlockFiscalPeriod,
} from "@/lib/accounting/service";
import { draftJournalSchema, openingBalanceSchema, reversalSchema } from "@/lib/accounting/schemas";
import { ensureDefaultChart } from "@/lib/ops/service";
import { createClient } from "@/lib/supabase/server";
import { hasPermission, requireWorkspace } from "@/lib/workspace/access";
import { runAction, required } from "@/app/actions/helpers";
import type { ActionState } from "@/components/workspace/action-form";
import { rejectDemoWrite } from "@/lib/demo/request";

function journalLines(formData: FormData) {
  const accountIds = formData.getAll("accountId").map((value) => String(value));
  const descriptions = formData.getAll("lineDescription").map((value) => String(value));
  const debits = formData.getAll("debit").map((value) => String(value).trim() || "0");
  const credits = formData.getAll("credit").map((value) => String(value).trim() || "0");
  return accountIds.map((accountId, index) => ({
    accountId,
    description: descriptions[index] ?? "",
    debit: debits[index] ?? "0",
    credit: credits[index] ?? "0",
  }));
}

async function requirePermission(permission: string) {
  const workspace = await requireWorkspace();
  if (!hasPermission(workspace.session, permission)) {
    throw new Error("Anda tidak mempunyai kebenaran untuk tindakan ini.");
  }
  return workspace;
}

export async function ensureChartAction(_state: ActionState, _formData: FormData) {
  await rejectDemoWrite();
  return runAction("/app/settings/accounts", async (companyId) => {
    await ensureDefaultChart(companyId);
  });
}

export async function createFiscalYearAction(_state: ActionState, formData: FormData) {
  await rejectDemoWrite();
  return runAction("/app/settings/fiscal-years", async (companyId) => {
    await createFiscalYear(companyId, Number(required(formData, "startYear")));
  });
}

export async function createAccountAction(_state: ActionState, formData: FormData) {
  await rejectDemoWrite();
  return runAction("/app/settings/accounts", async (companyId) => {
    const supabase = await createClient();
    const typeCode = required(formData, "accountTypeCode");
    const { data: accountType, error: typeError } = await supabase
      .from("account_types")
      .select("code, normal_balance")
      .eq("code", typeCode)
      .maybeSingle();
    if (typeError || !accountType) throw new Error("Jenis akaun tidak sah");
    const { error } = await supabase.from("chart_of_accounts").insert({
      company_id: companyId,
      code: required(formData, "code"),
      name: required(formData, "name"),
      account_type_code: accountType.code,
      normal_balance: accountType.normal_balance,
      is_postable: true,
    });
    if (error) throw new Error(error.message);
  });
}

export async function configureMappingsAction(_state: ActionState, formData: FormData) {
  await rejectDemoWrite();
  return runAction("/app/settings/mappings", async (companyId) => {
    const supabase = await createClient();
    const { error: arError } = await supabase.rpc("configure_ar_settings", {
      p_company_id: companyId,
      p_receivable: required(formData, "receivable"),
      p_revenue: required(formData, "revenue"),
      p_bank: required(formData, "bank"),
      p_advances: required(formData, "arAdvances"),
      p_opening_equity: required(formData, "openingEquity"),
      p_tax: String(formData.get("outputTax") ?? "") || null,
      p_cash: String(formData.get("cash") ?? "") || null,
    });
    if (arError) throw new Error(arError.message);
    const { error: apError } = await supabase.rpc("configure_ap_settings", {
      p_company_id: companyId,
      p_payable: required(formData, "payable"),
      p_advances: required(formData, "apAdvances"),
      p_bank: required(formData, "bank"),
      p_opening_equity: required(formData, "openingEquity"),
      p_input_tax: String(formData.get("inputTax") ?? "") || null,
      p_cash: String(formData.get("cash") ?? "") || null,
    });
    if (apError) throw new Error(apError.message);
  });
}

export async function createJournalAction(_state: ActionState, formData: FormData) {
  await rejectDemoWrite();
  return runAction("/app/journals", async (companyId) => {
    await requirePermission("journal.draft");
    const parsed = draftJournalSchema.safeParse({
      companyId,
      journalDate: required(formData, "journalDate"),
      description: required(formData, "description"),
      lines: journalLines(formData),
    });
    if (!parsed.success) throw new Error(parsed.error.issues[0]?.message ?? "Jurnal tidak sah");
    await createDraftJournal(parsed.data);
  });
}

export async function postJournalAction(_state: ActionState, formData: FormData) {
  return runAction("/app/journals", async () => {
    await requirePermission("journal.post");
    await postJournal(required(formData, "id"));
    revalidatePath("/app/documents");
  });
}

export async function cancelJournalAction(_state: ActionState, formData: FormData) {
  return runAction("/app/journals", async () => {
    await requirePermission("journal.draft");
    await cancelDraftJournal(required(formData, "id"));
  });
}

export async function reverseJournalAction(_state: ActionState, formData: FormData) {
  await rejectDemoWrite();
  return runAction("/app/journals", async () => {
    await requirePermission("journal.reverse");
    const parsed = reversalSchema.safeParse({
      reversalDate: required(formData, "reversalDate"),
      reason: required(formData, "reason"),
    });
    if (!parsed.success) throw new Error("Tarikh dan sebab songsangan diperlukan");
    await reverseJournal(required(formData, "id"), parsed.data.reversalDate, parsed.data.reason);
  });
}

export async function postOpeningBalanceAction(_state: ActionState, formData: FormData) {
  await rejectDemoWrite();
  return runAction("/app/opening-balances", async (companyId) => {
    await requirePermission("opening_balance.post");
    const parsed = openingBalanceSchema.safeParse({
      companyId,
      fiscalYearId: required(formData, "fiscalYearId"),
      journalDate: required(formData, "journalDate"),
      lines: journalLines(formData),
    });
    if (!parsed.success) throw new Error(parsed.error.issues[0]?.message ?? "Baki awal tidak sah");
    await postOpeningBalances(parsed.data);
  });
}

export async function lockPeriodAction(formData: FormData) {
  await rejectDemoWrite();
  await requirePermission("period.lock");
  await lockFiscalPeriod(required(formData, "id"));
  revalidatePath("/app/settings/fiscal-years");
}

export async function unlockPeriodAction(formData: FormData) {
  await rejectDemoWrite();
  await requirePermission("period.lock");
  await unlockFiscalPeriod(required(formData, "id"));
  revalidatePath("/app/settings/fiscal-years");
}

export async function closePeriodAction(formData: FormData) {
  await rejectDemoWrite();
  await requirePermission("period.close");
  await closeFiscalPeriod(required(formData, "id"));
  revalidatePath("/app/settings/fiscal-years");
}

export async function reopenPeriodAction(formData: FormData) {
  await rejectDemoWrite();
  await requirePermission("period.reopen");
  await reopenFiscalPeriod(required(formData, "id"));
  revalidatePath("/app/settings/fiscal-years");
}
