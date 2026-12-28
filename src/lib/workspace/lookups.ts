import { createReadClient } from "@/lib/supabase/read";

export async function customerOptions(companyId: string) {
  const supabase = await createReadClient();
  const { data } = await supabase
    .from("customers")
    .select("id, customer_code, name")
    .eq("company_id", companyId)
    .order("customer_code");
  return (data ?? []).map((row) => ({ value: row.id, label: `${row.customer_code} · ${row.name}` }));
}

export async function supplierOptions(companyId: string) {
  const supabase = await createReadClient();
  const { data } = await supabase
    .from("suppliers")
    .select("id, supplier_code, registered_name")
    .eq("company_id", companyId)
    .order("supplier_code");
  return (data ?? []).map((row) => ({ value: row.id, label: `${row.supplier_code} · ${row.registered_name}` }));
}

export async function accountOptions(companyId: string, typeCodes?: string[]) {
  const supabase = await createReadClient();
  let query = supabase
    .from("chart_of_accounts")
    .select("id, code, name, account_type_code")
    .eq("company_id", companyId)
    .eq("is_active", true)
    .eq("is_postable", true)
    .order("code");
  if (typeCodes?.length) query = query.in("account_type_code", typeCodes);
  const { data } = await query;
  return (data ?? []).map((row) => ({ value: row.id, label: `${row.code} · ${row.name}` }));
}

/** Bank accounts plus the cash and bank accounts mapped for operations. */
export async function cashAccountOptions(companyId: string) {
  const supabase = await createReadClient();
  const [{ data: settings }, { data: accounts }] = await Promise.all([
    supabase.from("ops_settings").select("cash_account_id, bank_account_id").eq("company_id", companyId).maybeSingle(),
    supabase
      .from("chart_of_accounts")
      .select("id, code, name, account_type_code")
      .eq("company_id", companyId)
      .eq("is_active", true)
      .eq("is_postable", true)
      .in("account_type_code", ["bank", "current_asset"])
      .order("code"),
  ]);
  const mapped = new Set([settings?.cash_account_id, settings?.bank_account_id].filter(Boolean));
  return (accounts ?? [])
    .filter((row) => !settings || row.account_type_code === "bank" || mapped.has(row.id))
    .map((row) => ({ value: row.id, label: `${row.code} · ${row.name}` }));
}

export async function productOptions(companyId: string, stockOnly = false) {
  const supabase = await createReadClient();
  let query = supabase
    .from("products")
    .select("id, sku, name")
    .eq("company_id", companyId)
    .eq("is_active", true);
  if (stockOnly) query = query.eq("track_stock", true);
  const { data } = await query.order("sku");
  return (data ?? []).map((row) => ({ value: row.id, label: `${row.sku} · ${row.name}` }));
}
