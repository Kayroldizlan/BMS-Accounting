import "server-only";

import {
  aggregatePostedStatement,
  ledgerStatementInput,
  type LedgerRow,
  type StatementKind,
  type StatementRow,
} from "@/lib/accounting/posted-statements";
import { isDemoReadSession } from "@/lib/demo/request";
import { balanceSheet, profitAndLoss } from "@/lib/ops/service";
import { createReadClient } from "@/lib/supabase/read";

const PAGE_SIZE = 1000;

type Range = { from?: string; to?: string; asOf?: string };
type Client = Awaited<ReturnType<typeof createReadClient>>;

async function fetchPages<T>(
  load: (from: number, to: number) => PromiseLike<{ data: T[] | null; error: { message: string } | null }>,
): Promise<T[]> {
  const rows: T[] = [];
  for (let start = 0; ; start += PAGE_SIZE) {
    const { data, error } = await load(start, start + PAGE_SIZE - 1);
    if (error) throw new Error(error.message);
    const chunk = data ?? [];
    rows.push(...chunk);
    if (chunk.length < PAGE_SIZE) break;
  }
  return rows;
}

// general_ledger needs only report.read and returns posted and reversed lines.
async function loadLedgerInput(supabase: Client, companyId: string, range: Range) {
  const rows = await fetchPages<LedgerRow>((from, to) =>
    supabase
      .rpc("general_ledger", {
        p_company_id: companyId,
        p_from: range.from ?? null,
        p_to: range.asOf ?? range.to ?? null,
      })
      .order("account_code")
      .order("journal_date")
      .order("journal_id")
      .order("debit")
      .order("credit")
      .order("line_description")
      .range(from, to),
  );
  return ledgerStatementInput(rows);
}

async function loadPostedStatement(companyId: string, statement: StatementKind, range: Range): Promise<StatementRow[]> {
  const supabase = await createReadClient();
  const [accounts, types, categories, { journals, lines }] = await Promise.all([
    fetchPages<{ id: string; code: string; name: string; account_type_code: string }>((from, to) =>
      supabase
        .from("chart_of_accounts")
        .select("id, code, name, account_type_code")
        .eq("company_id", companyId)
        .order("code")
        .range(from, to),
    ),
    fetchPages<{ code: string; category_code: string }>((from, to) =>
      supabase.from("account_types").select("code, category_code").order("code").range(from, to),
    ),
    fetchPages<{ code: string; statement: string; normal_balance: string }>((from, to) =>
      supabase.from("account_categories").select("code, statement, normal_balance").order("code").range(from, to),
    ),
    loadLedgerInput(supabase, companyId, range),
  ]);

  return aggregatePostedStatement({
    statement,
    accounts: accounts.map((account) => ({
      id: account.id,
      code: account.code,
      name: account.name,
      accountTypeCode: account.account_type_code,
    })),
    types: types.map((row) => ({ code: row.code, categoryCode: row.category_code })),
    categories: categories.map((row) => ({
      code: row.code,
      statement: row.statement,
      normalBalance: row.normal_balance,
    })),
    journals,
    lines,
    from: range.from,
    to: range.to,
    asOf: range.asOf,
  });
}

export async function loadProfitAndLoss(companyId: string, from: string, to: string): Promise<StatementRow[]> {
  if (await isDemoReadSession()) {
    return ((await profitAndLoss(companyId, from, to)) ?? []) as StatementRow[];
  }
  return loadPostedStatement(companyId, "profit_and_loss", { from, to });
}

export async function loadBalanceSheet(companyId: string, asOf: string): Promise<StatementRow[]> {
  if (await isDemoReadSession()) {
    return ((await balanceSheet(companyId, asOf)) ?? []) as StatementRow[];
  }
  return loadPostedStatement(companyId, "balance_sheet", { asOf });
}
