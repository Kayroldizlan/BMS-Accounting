import { EmptyState } from "@/components/workspace/empty-state";
import { PageHeader } from "@/components/workspace/page-header";
import { PeriodFilters } from "@/components/workspace/period-filters";
import { RecordTable } from "@/components/workspace/record-table";
import { arAging } from "@/lib/ar/service";
import { t } from "@/lib/i18n/messages";
import { requireWorkspace } from "@/lib/workspace/access";
import { displayMoney } from "@/lib/workspace/format";
import { getWorkspacePeriod } from "@/lib/workspace/period";

export default async function ArAgingPage({
  searchParams,
}: {
  searchParams: Promise<{ year?: string; month?: string }>;
}) {
  const { company, locale } = await requireWorkspace();
  const period = await getWorkspacePeriod(company.id, await searchParams);
  let rows: Array<Record<string, string>> = [];
  try {
    rows = ((await arAging(company.id, period.to)) ?? []) as Array<Record<string, string>>;
  } catch {
    rows = [];
  }

  return (
    <div className="space-y-6">
      <PageHeader title={t(locale, "aging")} description={`Setakat ${period.to}`} />
      <PeriodFilters locale={locale} period={period} />
      {rows.length === 0 ? (
        <EmptyState title={t(locale, "emptyTitle")} body={t(locale, "emptyBody")} />
      ) : (
        <RecordTable
          columns={["Pelanggan", "Semasa", "1-30", "31-60", "61-90", ">90", "Jumlah"]}
          rows={rows.map((row) => [
            row.customer_code,
            displayMoney(row.current_amount),
            displayMoney(row.days_1_30),
            displayMoney(row.days_31_60),
            displayMoney(row.days_61_90),
            displayMoney(row.days_over_90),
            displayMoney(row.total_outstanding),
          ])}
        />
      )}
    </div>
  );
}
