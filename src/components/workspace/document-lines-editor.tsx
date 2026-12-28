"use client";

import { useState } from "react";

import { Button } from "@/components/ui/button";

type Line = {
  description: string;
  quantity: string;
  unitPrice: string;
  amount: string;
  taxAmount: string;
  accountId: string;
};

const emptyLine = (): Line => ({ description: "", quantity: "1", unitPrice: "", amount: "", taxAmount: "", accountId: "" });

export function DocumentLinesEditor({
  mode,
  accounts,
  withTax = false,
}: {
  mode: "quantityPrice" | "amount" | "requisition";
  accounts?: Array<{ value: string; label: string }>;
  withTax?: boolean;
}) {
  const [lines, setLines] = useState<Line[]>([emptyLine()]);

  function update(index: number, patch: Partial<Line>) {
    setLines((current) => current.map((line, lineIndex) => (lineIndex === index ? { ...line, ...patch } : line)));
  }

  return (
    <div className="space-y-3">
      {lines.map((line, index) => (
        <div key={index} className="grid gap-2 rounded-xl border p-3 sm:grid-cols-2">
          <label className="grid gap-1 text-sm sm:col-span-2">
            Keterangan
            <input
              name="description"
              value={line.description}
              onChange={(event) => update(index, { description: event.target.value })}
              required
              maxLength={300}
              className="h-8 rounded-lg border bg-background px-2"
            />
          </label>
          {accounts ? (
            <label className="grid gap-1 text-sm sm:col-span-2">
              Akaun
              <select
                name="expenseAccountId"
                value={line.accountId}
                onChange={(event) => update(index, { accountId: event.target.value })}
                required
                className="h-8 rounded-lg border bg-background px-2"
              >
                <option value="">—</option>
                {accounts.map((account) => (
                  <option key={account.value} value={account.value}>{account.label}</option>
                ))}
              </select>
            </label>
          ) : null}
          {mode === "amount" ? (
            <>
              <label className="grid gap-1 text-sm">
                {withTax ? "Amaun (termasuk cukai)" : "Amaun"}
                <input
                  name="amount"
                  inputMode="decimal"
                  value={line.amount}
                  onChange={(event) => update(index, { amount: event.target.value })}
                  required
                  className="h-8 rounded-lg border bg-background px-2"
                />
              </label>
              {withTax ? (
                <label className="grid gap-1 text-sm">
                  Cukai dalam amaun
                  <input
                    name="taxAmount"
                    inputMode="decimal"
                    placeholder="0.00"
                    value={line.taxAmount}
                    onChange={(event) => update(index, { taxAmount: event.target.value })}
                    className="h-8 rounded-lg border bg-background px-2"
                  />
                </label>
              ) : null}
            </>
          ) : (
            <>
              <label className="grid gap-1 text-sm">
                Kuantiti
                <input
                  name="quantity"
                  inputMode="decimal"
                  value={line.quantity}
                  onChange={(event) => update(index, { quantity: event.target.value })}
                  required
                  className="h-8 rounded-lg border bg-background px-2"
                />
              </label>
              <label className="grid gap-1 text-sm">
                {mode === "requisition" ? "Anggaran harga" : "Harga unit"}
                <input
                  name="unitPrice"
                  inputMode="decimal"
                  value={line.unitPrice}
                  onChange={(event) => update(index, { unitPrice: event.target.value })}
                  required
                  className="h-8 rounded-lg border bg-background px-2"
                />
              </label>
            </>
          )}
        </div>
      ))}
      <div className="flex gap-2">
        <Button type="button" variant="outline" onClick={() => setLines((current) => [...current, emptyLine()])}>
          Tambah baris
        </Button>
        {lines.length > 1 ? (
          <Button type="button" variant="outline" onClick={() => setLines((current) => current.slice(0, -1))}>
            Buang baris akhir
          </Button>
        ) : null}
      </div>
    </div>
  );
}
