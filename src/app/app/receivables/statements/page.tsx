import { EmptyState } from "@/components/workspace/empty-state";
import { PageHeader } from "@/components/workspace/page-header";
import { PeriodFilters } from "@/components/workspace/period-filters";
import { RecordTable } from "@/components/workspace/record-table";
import { customerStatement } from "@/lib/ar/service";
import { t } from "@/lib/i18n/messages";
import { requireWorkspace } from "@/lib/workspace/access";
import { displayMoney } from "@/lib/workspace/format";
import { customerOptions } from "@/lib/workspace/lookups";
import { getWorkspacePeriod } from "@/lib/workspace/period";

const DOCUMENT_LABELS: Record<string, string> = {
  opening: "Baki pembukaan",
  invoice: "Invois",
  credit_note: "Nota kredit",
  credit_note_reversal: "Songsangan nota kredit",
  debit_note: "Nota debit",
  receipt: "Resit",
  refund: "Bayaran balik",
};

export default async function ArStatementsPage({
  searchParams,
}: {
  searchParams: Promise<{ year?: string; month?: string; customerId?: string }>;
}) {
  const { company, locale } = await requireWorkspace();
  const params = await searchParams;
  const period = await getWorkspacePeriod(company.id, params);
  const customers = await customerOptions(company.id);
  const customerId = params.customerId ?? customers[0]?.value;
  let rows: Array<Record<string, string>> = [];
  if (customerId) {
    try {
      rows = ((await customerStatement(company.id, customerId, period.from, period.to)) ?? []) as Array<Record<string, string>>;
    } catch {
      rows = [];
    }
  }

  return (
    <div className="space-y-6">
      <PageHeader title={t(locale, "statements")} description="Penyata membaca dokumen yang telah dipos. Nota kredit yang disongsangkan diimbangi pada tarikh songsangan." />
      <PeriodFilters locale={locale} period={period} />
      <form className="flex gap-2">
        <select name="customerId" aria-label="Pelanggan" defaultValue={customerId} className="h-8 rounded-lg border px-2 text-sm">
          {customers.map((customer) => (
            <option key={customer.value} value={customer.value}>{customer.label}</option>
          ))}
        </select>
        <button className="h-8 rounded-lg border px-3 text-sm" type="submit">Papar</button>
      </form>
      {rows.length === 0 ? (
        <EmptyState title={t(locale, "emptyTitle")} body={t(locale, "emptyBody")} />
      ) : (
        <RecordTable
          columns={["Tarikh", "Jenis", "Rujukan", "Debit", "Kredit", "Baki"]}
          rows={rows.map((row) => [
            row.entry_date ?? row.document_date ?? "—",
            DOCUMENT_LABELS[row.document_type ?? ""] ?? row.document_type ?? "—",
            row.document_number ?? "—",
            displayMoney(row.debit ?? "0"),
            displayMoney(row.credit ?? "0"),
            displayMoney(row.balance ?? row.running_balance ?? "0"),
          ])}
        />
      )}
    </div>
  );
}
