import { parseMoney } from "@/lib/accounting/money";

export type ProfitLossAmount = {
  category?: string | null;
  amount?: string | number | null;
};

/** Current earnings equal revenue minus cost of sales and expenses. */
export function currentEarnings(rows: ProfitLossAmount[]): bigint {
  return rows.reduce((total, row) => {
    const amount = parseMoney(String(row.amount ?? "0"));
    if (row.category === "revenue") return total + amount;
    return total - amount;
  }, 0n);
}
