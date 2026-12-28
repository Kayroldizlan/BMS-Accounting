import { describe, expect, it } from "vitest";

import { aggregatePostedStatement } from "@/lib/accounting/posted-statements";

const types = [
  { code: "bank", categoryCode: "asset" },
  { code: "operating_expense", categoryCode: "expense" },
];

const categories = [
  { code: "asset", statement: "balance_sheet", normalBalance: "debit" },
  { code: "expense", statement: "profit_and_loss", normalBalance: "debit" },
];

const accounts = [
  { id: "cash", code: "1000", name: "Tunai", accountTypeCode: "bank" },
  { id: "expense", code: "6000", name: "Perbelanjaan", accountTypeCode: "operating_expense" },
];

describe("posted statements", () => {
  it("ignores draft and cancelled journal lines", () => {
    const rows = aggregatePostedStatement({
      statement: "profit_and_loss",
      accounts,
      types,
      categories,
      journals: [
        { id: "posted", status: "posted", journalDate: "2026-12-28" },
        { id: "draft", status: "draft", journalDate: "2026-12-28" },
        { id: "cancelled", status: "cancelled", journalDate: "2026-12-28" },
      ],
      lines: [
        { journalId: "posted", accountId: "expense", debit: "0.7500", credit: "0" },
        { journalId: "draft", accountId: "expense", debit: "9.0000", credit: "0" },
        { journalId: "cancelled", accountId: "expense", debit: "0.5000", credit: "0" },
      ],
      from: "2026-12-01",
      to: "2026-12-31",
    });

    expect(rows.find((row) => row.account_code === "6000")?.amount).toBe("0.7500");
  });

  it("nets a posted journal with its reversal on the balance sheet", () => {
    const rows = aggregatePostedStatement({
      statement: "balance_sheet",
      accounts,
      types,
      categories,
      journals: [
        { id: "posted", status: "reversed", journalDate: "2026-12-28" },
        { id: "reversal", status: "posted", journalDate: "2026-12-28" },
      ],
      lines: [
        { journalId: "posted", accountId: "cash", debit: "0", credit: "0.7500" },
        { journalId: "reversal", accountId: "cash", debit: "0.7500", credit: "0" },
      ],
      asOf: "2026-12-31",
    });

    expect(rows.find((row) => row.account_code === "1000")?.amount).toBe("0.0000");
  });
});
