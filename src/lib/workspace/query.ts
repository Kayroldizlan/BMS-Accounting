import { createReadClient } from "@/lib/supabase/read";

export async function companySelect<T extends Record<string, unknown>>(
  table: string,
  columns: string,
  companyId: string,
  order?: { column: string; ascending?: boolean },
  filter?: { column: string; values: string[] },
): Promise<T[]> {
  if (filter && filter.values.length === 0) return [];
  const supabase = await createReadClient();
  let query = supabase.from(table).select(columns).eq("company_id", companyId);
  if (filter) query = query.in(filter.column, filter.values);
  if (order) {
    query = query.order(order.column, { ascending: order.ascending ?? false });
  }
  const { data, error } = await query;
  if (error) return [];
  return (data ?? []) as unknown as T[];
}

export async function companyCount(table: string, companyId: string): Promise<number> {
  const supabase = await createReadClient();
  const { count, error } = await supabase
    .from(table)
    .select("id", { count: "exact", head: true })
    .eq("company_id", companyId);
  if (error) return 0;
  return count ?? 0;
}
