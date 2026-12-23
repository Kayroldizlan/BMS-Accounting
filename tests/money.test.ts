import { describe, expect, it } from "vitest";

import {
  assertBalancedJournal,
  formatMoney,
  formatMyrDisplay,
  parseMoney,
} from "@/lib/accounting/money";

describe("MYR money", () => {
  it("parses decimal strings without floating point", () => {
    expect(parseMoney("10.10")).toBe(101000n);
    expect(formatMoney(parseMoney("10.1"))).toBe("10.1000");
  });

  it("displays ringgit to two sen", () => {
    expect(formatMyrDisplay(parseMoney("124.0950"))).toBe("RM 124.10");
  });

  it("accepts a balanced journal", () => {
    expect(() =>
      assertBalancedJournal([
        { debit: "100.00", credit: "0" },
        { debit: "0", credit: "100.00" },
      ]),
    ).not.toThrow();
  });

  it("rejects an unbalanced journal", () => {
    expect(() =>
      assertBalancedJournal([
        { debit: "100.00", credit: "0" },
        { debit: "0", credit: "90.00" },
      ]),
    ).toThrow(/unbalanced/);
  });
});
