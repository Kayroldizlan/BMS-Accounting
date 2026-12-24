"use client";

import { useMemo, useState } from "react";

import { Button } from "@/components/ui/button";
import { formatMoney, parseMoney } from "@/lib/accounting/money";

type AccountOption = { value: string; label: string };

type Line = {
  accountId: string;
  description: string;
  debit: string;
  credit: string;
};

const emptyLine = (): Line => ({ accountId: "", description: "", debit: "", credit: "" });

function lineAmount(value: string): bigint {
  const trimmed = value.trim();
  if (!trimmed) return 0n;
  return parseMoney(trimmed);
}

export function JournalLinesEditor({ accounts }: { accounts: AccountOption[] }) {
  const [lines, setLines] = useState<Line[]>([emptyLine(), emptyLine()]);

  const totals = useMemo(() => {
    try {
      const debit = lines.reduce((sum, line) => sum + lineAmount(line.debit), 0n);
      const credit = lines.reduce((sum, line) => sum + lineAmount(line.credit), 0n);
      return { debit, credit, error: null as string | null };
    } catch (error) {
      return {
        debit: 0n,
        credit: 0n,
        error: error instanceof Error ? error.message : "Amaun tidak sah",
      };
    }
  }, [lines]);

  function update(index: number, patch: Partial<Line>) {
    setLines((current) => current.map((line, lineIndex) => (lineIndex === index ? { ...line, ...patch } : line)));
  }

  const balanced = !totals.error && totals.debit === totals.credit && totals.debit > 0n;

  return (
    <div className="space-y-3">
      <div className="overflow-x-auto rounded-xl border">
        <table className="w-full text-sm">
          <thead>
            <tr className="border-b text-left">
              <th className="p-2 font-medium">Akaun</th>
              <th className="p-2 font-medium">Keterangan</th>
              <th className="p-2 font-medium">Debit</th>
              <th className="p-2 font-medium">Kredit</th>
            </tr>
          </thead>
          <tbody>
            {lines.map((line, index) => (
              <tr key={index} className="border-b last:border-0">
                <td className="p-2">
                  <select
                    name="accountId"
                    value={line.accountId}
                    onChange={(event) => update(index, { accountId: event.target.value })}
                    required
                    className="h-8 w-full min-w-48 rounded-lg border bg-background px-2"
                  >
                    <option value="">—</option>
                    {accounts.map((account) => (
                      <option key={account.value} value={account.value}>{account.label}</option>
                    ))}
                  </select>
                </td>
                <td className="p-2">
                  <input
                    name="lineDescription"
                    value={line.description}
                    onChange={(event) => update(index, { description: event.target.value })}
                    maxLength={200}
                    className="h-8 w-full min-w-36 rounded-lg border bg-background px-2"
                  />
                </td>
                <td className="p-2">
                  <input
                    name="debit"
                    inputMode="decimal"
                    value={line.debit}
                    onChange={(event) => update(index, { debit: event.target.value, credit: event.target.value ? "" : line.credit })}
                    className="h-8 w-28 rounded-lg border bg-background px-2"
                  />
                </td>
                <td className="p-2">
                  <input
                    name="credit"
                    inputMode="decimal"
                    value={line.credit}
                    onChange={(event) => update(index, { credit: event.target.value, debit: event.target.value ? "" : line.debit })}
                    className="h-8 w-28 rounded-lg border bg-background px-2"
                  />
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
      <div className="flex flex-wrap items-center gap-3 text-sm">
        <Button type="button" variant="outline" onClick={() => setLines((current) => [...current, emptyLine()])}>
          Tambah baris
        </Button>
        {lines.length > 2 ? (
          <Button type="button" variant="outline" onClick={() => setLines((current) => current.slice(0, -1))}>
            Buang baris akhir
          </Button>
        ) : null}
        <p className={balanced ? "text-muted-foreground" : "text-destructive"}>
          {totals.error
            ? totals.error
            : `Debit RM ${formatMoney(totals.debit)} · Kredit RM ${formatMoney(totals.credit)}${balanced ? " · Seimbang" : " · Belum seimbang"}`}
        </p>
      </div>
    </div>
  );
}
