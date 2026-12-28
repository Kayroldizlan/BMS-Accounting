import { describe, expect, it } from "vitest";

import { currentEarnings } from "@/lib/accounting/current-earnings";
import { formatMoney } from "@/lib/accounting/money";

describe("current earnings", () => {
  it("subtracts expenses from revenue for the balance sheet", () => {
    const earnings = currentEarnings([
      { category: "revenue", amount: "10.0000" },
      { category: "cost_of_sales", amount: "2.5000" },
      { category: "expense", amount: "3.3000" },
    ]);
    expect(formatMoney(earnings)).toBe("4.2000");
  });
});
