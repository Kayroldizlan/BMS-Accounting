import { EmptyState } from "@/components/workspace/empty-state";
import { PageHeader } from "@/components/workspace/page-header";
import { PeriodFilters } from "@/components/workspace/period-filters";
import { RecordTable } from "@/components/workspace/record-table";
import { supplierStatement } from "@/lib/ap/service";
import { t } from "@/lib/i18n/messages";
import { requireWorkspace } from "@/lib/workspace/access";
import { displayMoney } from "@/lib/workspace/format";
import { supplierOptions } from "@/lib/workspace/lookups";
import { getWorkspacePeriod } from "@/lib/workspace/period";

export default async function ApStatementsPage({
  searchParams,
}: {
  searchParams: Promise<{ year?: string; month?: string; supplierId?: string }>;
}) {
  const { company, locale } = await requireWorkspace();
  const params = await searchParams;
  const period = await getWorkspacePeriod(company.id, params);
  const suppliers = await supplierOptions(company.id);
  const supplierId = params.supplierId ?? suppliers[0]?.value;
  let rows: Array<Record<string, string>> = [];
  if (supplierId) {
    try {
      rows = ((await supplierStatement(company.id, supplierId, period.from, period.to)) ?? []) as Array<Record<string, string>>;
    } catch {
      rows = [];
    }
  }

  return (
    <div className="space-y-6">
      <PageHeader title={t(locale, "statements")} description="Penyata pembekal membaca dokumen yang telah dipos." />
      <PeriodFilters locale={locale} period={period} />
      <form className="flex gap-2">
        <select name="supplierId" defaultValue={supplierId} className="h-8 rounded-lg border px-2 text-sm">
          {suppliers.map((supplier) => (
            <option key={supplier.value} value={supplier.value}>{supplier.label}</option>
          ))}
        </select>
        <button className="h-8 rounded-lg border px-3 text-sm" type="submit">Papar</button>
      </form>
      {rows.length === 0 ? (
        <EmptyState title={t(locale, "emptyTitle")} body={t(locale, "emptyBody")} />
      ) : (
        <RecordTable
          columns={["Tarikh", "Rujukan", "Debit", "Kredit", "Baki"]}
          rows={rows.map((row) => [
            row.entry_date ?? "—",
            row.document_number ?? "—",
            displayMoney(row.debit ?? "0"),
            displayMoney(row.credit ?? "0"),
            displayMoney(row.balance ?? "0"),
          ])}
        />
      )}
    </div>
  );
}
