import { readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";

import { canReverseJournalSource, creditNoteHref, invoiceActions } from "@/lib/accounting/corrections";
import { aggregatePostedStatement, ledgerStatementInput } from "@/lib/accounting/posted-statements";
import { ROLE_PERMISSIONS, type Role } from "@/lib/auth/permissions";
import { visibleNavGroups } from "@/lib/nav";

function grants(role: Role): string[] {
  return [...ROLE_PERMISSIONS[role]];
}

function hrefs(role: Role): string[] {
  return visibleNavGroups(grants(role)).flatMap((group) => group.items.map((item) => item.href));
}

function can(role: Role) {
  const allowed = grants(role);
  return (permission: string) => allowed.includes(permission);
}

describe("invoice corrections", () => {
  it("offers post and cancel only before posting", () => {
    expect(invoiceActions({ status: "draft", outstanding: "0" }, can("owner"))).toEqual({ post: true, cancel: true, credit: false });
    expect(invoiceActions({ status: "approved", outstanding: "0" }, can("owner"))).toEqual({ post: true, cancel: true, credit: false });
    expect(invoiceActions({ status: "posted", outstanding: "10.0000" }, can("owner"))).toEqual({ post: false, cancel: false, credit: true });
  });

  it("offers no correction for cancelled, credited, or settled invoices", () => {
    for (const status of ["cancelled", "credited", "paid"]) {
      expect(invoiceActions({ status, outstanding: "0.0000" }, can("owner"))).toEqual({ post: false, cancel: false, credit: false });
    }
  });

  it("respects role permissions", () => {
    expect(invoiceActions({ status: "draft" }, can("bookkeeper"))).toEqual({ post: false, cancel: false, credit: false });
    expect(invoiceActions({ status: "posted", outstanding: 5 }, can("bookkeeper")).credit).toBe(true);
    for (const role of ["auditor", "viewer"] as const) {
      expect(invoiceActions({ status: "draft" }, can(role))).toEqual({ post: false, cancel: false, credit: false });
      expect(invoiceActions({ status: "posted", outstanding: "5" }, can(role)).credit).toBe(false);
    }
  });

  it("links to a preselected credit note", () => {
    expect(creditNoteHref("abc")).toBe("/app/sales/credit-notes?invoice=abc");
  });

  it("keeps direct journal reversal away from system journals", () => {
    expect(canReverseJournalSource("manual")).toBe(true);
    expect(canReverseJournalSource("opening_balance")).toBe(true);
    for (const source of ["sales_invoice", "sales_credit_note", "expense", "cash_sale", "fixed_asset", "reversal"]) {
      expect(canReverseJournalSource(source)).toBe(false);
    }
  });
});

describe("role navigation", () => {
  it("shows bookkeeper entry screens without posting-only screens", () => {
    const nav = hrefs("bookkeeper");
    expect(nav).toEqual(expect.arrayContaining(["/app/sales/invoices", "/app/expenses", "/app/sales/cash", "/app/journals"]));
    expect(nav).not.toContain("/app/transfers");
    expect(nav).not.toContain("/app/assets");
    expect(nav).not.toContain("/app/equity");
    expect(nav).not.toContain("/app/opening-balances");
  });

  it("shows auditor reports and journals but no entry screens", () => {
    const nav = hrefs("auditor");
    expect(nav).toEqual(expect.arrayContaining(["/app/journals", "/app/reports/profit-loss", "/app/customers"]));
    expect(nav).not.toContain("/app/sales/invoices");
    expect(nav).not.toContain("/app/expenses");
  });

  it("shows viewer reports without journals", () => {
    const nav = hrefs("viewer");
    expect(nav).toEqual(expect.arrayContaining(["/app/reports/profit-loss", "/app/reports/balance-sheet", "/app/inventory/stock"]));
    expect(nav).not.toContain("/app/journals");
    expect(nav).not.toContain("/app/customers");
  });
});

describe("ledger-backed statements", () => {
  it("aggregates general ledger rows for report-only roles", () => {
    const input = ledgerStatementInput([
      { journal_id: "a", journal_date: "2026-05-05", account_id: "rev", debit: 0, credit: 100 },
      { journal_id: "a", journal_date: "2026-05-05", account_id: "cash", debit: 100, credit: 0 },
      { journal_id: "b", journal_date: "2026-05-06", account_id: "rev", debit: "20.0000", credit: "0" },
    ]);
    const rows = aggregatePostedStatement({
      statement: "profit_and_loss",
      accounts: [{ id: "rev", code: "4000", name: "Jualan", accountTypeCode: "operating_revenue" }],
      types: [{ code: "operating_revenue", categoryCode: "revenue" }],
      categories: [{ code: "revenue", statement: "profit_and_loss", normalBalance: "credit" }],
      ...input,
      from: "2026-05-01",
      to: "2026-05-31",
    });
    expect(input.journals).toHaveLength(2);
    expect(rows[0]?.amount).toBe("80.0000");
  });

  it("ships an additive migration that filters statement journals", () => {
    const sql = readFileSync("supabase/migrations/202612280027_fix_statement_journal_filter.sql", "utf8");
    expect(sql.match(/je\.status IN \('posted', 'reversed'\)/g)).toHaveLength(2);
    expect(sql).not.toMatch(/LEFT JOIN public\.journal_entries/);
    expect(sql).not.toMatch(/\b(UPDATE|DELETE FROM|TRUNCATE)\b/);
  });
});
