"use server";

import { createFiscalYear } from "@/lib/accounting/service";
import { ensureDefaultChart } from "@/lib/ops/service";
import { createClient } from "@/lib/supabase/server";
import { runAction, required } from "@/app/actions/helpers";
import type { ActionState } from "@/components/workspace/action-form";

export async function ensureChartAction(_state: ActionState, _formData: FormData) {
  return runAction("/app/settings/accounts", async (companyId) => {
    await ensureDefaultChart(companyId);
  });
}

export async function createFiscalYearAction(_state: ActionState, formData: FormData) {
  return runAction("/app/settings/fiscal-years", async (companyId) => {
    await createFiscalYear(companyId, Number(required(formData, "startYear")));
  });
}

export async function createAccountAction(_state: ActionState, formData: FormData) {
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
