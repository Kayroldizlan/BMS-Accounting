import { formatMoney, parseMoney } from "@/lib/accounting/money";

export type StatementKind = "profit_and_loss" | "balance_sheet";

export type StatementAccount = {
  id: string;
  code: string;
  name: string;
  accountTypeCode: string;
};

export type StatementType = {
  code: string;
  categoryCode: string;
};

export type StatementCategory = {
  code: string;
  statement: string;
  normalBalance: string;
};

export type StatementJournal = {
  id: string;
  status: string;
  journalDate: string;
};

export type StatementLine = {
  journalId: string;
  accountId: string;
  debit: string;
  credit: string;
};

export type StatementRow = {
  account_code: string;
  account_name: string;
  category: string;
  amount: string;
};

const LEDGER_STATUSES = new Set(["posted", "reversed"]);

export type LedgerRow = {
  journal_id: string;
  journal_date: string;
  account_id: string;
  debit: string | number | null;
  credit: string | number | null;
};

// general_ledger already returns only posted and reversed journal lines.
export function ledgerStatementInput(rows: LedgerRow[]): { journals: StatementJournal[]; lines: StatementLine[] } {
  const journals = new Map<string, StatementJournal>();
  const lines = rows.map((row) => {
    journals.set(row.journal_id, { id: row.journal_id, status: "posted", journalDate: row.journal_date });
    return {
      journalId: row.journal_id,
      accountId: row.account_id,
      debit: String(row.debit ?? "0"),
      credit: String(row.credit ?? "0"),
    };
  });
  return { journals: [...journals.values()], lines };
}

export function signedAccountAmount(normalBalance: string, debit: bigint, credit: bigint): bigint {
  return normalBalance === "credit" ? credit - debit : debit - credit;
}

export function aggregatePostedStatement(input: {
  statement: StatementKind;
  accounts: StatementAccount[];
  types: StatementType[];
  categories: StatementCategory[];
  journals: StatementJournal[];
  lines: StatementLine[];
  from?: string;
  to?: string;
  asOf?: string;
}): StatementRow[] {
  const types = new Map(input.types.map((row) => [row.code, row]));
  const categories = new Map(input.categories.map((row) => [row.code, row]));
  const journals = new Map(
    input.journals
      .filter((journal) => LEDGER_STATUSES.has(journal.status))
      .filter((journal) => {
        if (input.statement === "balance_sheet") {
          return !input.asOf || journal.journalDate <= input.asOf;
        }
        if (input.from && journal.journalDate < input.from) return false;
        if (input.to && journal.journalDate > input.to) return false;
        return true;
      })
      .map((journal) => [journal.id, journal]),
  );

  const totals = new Map<string, { debit: bigint; credit: bigint }>();
  for (const line of input.lines) {
    if (!journals.has(line.journalId)) continue;
    const current = totals.get(line.accountId) ?? { debit: 0n, credit: 0n };
    current.debit += parseMoney(line.debit || "0");
    current.credit += parseMoney(line.credit || "0");
    totals.set(line.accountId, current);
  }

  return input.accounts
    .map((account) => {
      const type = types.get(account.accountTypeCode);
      const category = type ? categories.get(type.categoryCode) : undefined;
      if (!category || category.statement !== input.statement) return null;
      const total = totals.get(account.id) ?? { debit: 0n, credit: 0n };
      return {
        account_code: account.code,
        account_name: account.name,
        category: category.code,
        amount: formatMoney(signedAccountAmount(category.normalBalance, total.debit, total.credit)),
      };
    })
    .filter((row): row is StatementRow => row !== null)
    .sort((left, right) => left.account_code.localeCompare(right.account_code));
}
