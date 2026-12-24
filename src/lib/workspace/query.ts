import { createClient } from "@/lib/supabase/server";

export async function companySelect<T extends Record<string, unknown>>(
  table: string,
  columns: string,
  companyId: string,
  order?: { column: string; ascending?: boolean },
): Promise<T[]> {
  const supabase = await createClient();
  let query = supabase.from(table).select(columns).eq("company_id", companyId);
  if (order) {
    query = query.order(order.column, { ascending: order.ascending ?? false });
  }
  const { data, error } = await query;
  if (error) return [];
  return (data ?? []) as unknown as T[];
}

export async function companyCount(table: string, companyId: string): Promise<number> {
  const supabase = await createClient();
  const { count, error } = await supabase
    .from(table)
    .select("id", { count: "exact", head: true })
    .eq("company_id", companyId);
  if (error) return 0;
  return count ?? 0;
}
