import { EmptyState } from "@/components/workspace/empty-state";
import { PageHeader } from "@/components/workspace/page-header";
import { PeriodFilters } from "@/components/workspace/period-filters";
import { RecordTable } from "@/components/workspace/record-table";
import { t } from "@/lib/i18n/messages";
import { profitAndLoss } from "@/lib/ops/service";
import { requireWorkspace } from "@/lib/workspace/access";
import { displayMoney } from "@/lib/workspace/format";
import { getWorkspacePeriod } from "@/lib/workspace/period";

export default async function ProfitLossPage({
  searchParams,
}: {
  searchParams: Promise<{ year?: string; month?: string }>;
}) {
  const { company, locale } = await requireWorkspace();
  const period = await getWorkspacePeriod(await searchParams);
  let rows: Array<Record<string, string>> = [];
  try {
    rows = ((await profitAndLoss(company.id, period.from, period.to)) ?? []) as Array<Record<string, string>>;
  } catch {
    rows = [];
  }
  const visible = rows.filter((row) => row.amount && row.amount !== "0" && row.amount !== "0.0000");

  return (
    <div className="space-y-6">
      <PageHeader title={t(locale, "profitLoss")} description={`${period.from} – ${period.to}`} />
      <PeriodFilters locale={locale} period={period} />
      {visible.length === 0 ? (
        <EmptyState title={t(locale, "emptyTitle")} body={t(locale, "emptyBody")} />
      ) : (
        <RecordTable
          columns={["Kod", "Akaun", "Kategori", "Amaun"]}
          rows={visible.map((row) => [row.account_code, row.account_name, row.category, displayMoney(row.amount)])}
        />
      )}
    </div>
  );
}
