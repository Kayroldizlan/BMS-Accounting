import { describe, expect, it } from "vitest";

import { fiscalPeriodFor, fiscalYearLabel, periodsForFiscalYear } from "@/lib/accounting/fiscal";

describe("Malaysian financial year", () => {
  it("starts on 1 April and ends on 31 March", () => {
    expect(fiscalYearLabel("2026-04-01")).toBe("2026/2027");
    expect(fiscalYearLabel("2027-03-31")).toBe("2026/2027");
    expect(fiscalYearLabel("2027-04-01")).toBe("2027/2028");
  });

  it("numbers April as period 1 and March as period 12", () => {
    expect(fiscalPeriodFor("2026-04-15").periodNumber).toBe(1);
    expect(fiscalPeriodFor("2027-03-01").periodNumber).toBe(12);
    expect(fiscalPeriodFor("2027-03-01").endsOn).toBe("2027-03-31");
  });

  it("builds twelve periods for a financial year", () => {
    const periods = periodsForFiscalYear(2026);
    expect(periods).toHaveLength(12);
    expect(periods[0]?.startsOn).toBe("2026-04-01");
    expect(periods[11]?.endsOn).toBe("2027-03-31");
  });
});
