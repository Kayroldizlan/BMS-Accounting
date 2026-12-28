import { EmptyState } from "@/components/workspace/empty-state";
import { PageHeader } from "@/components/workspace/page-header";
import { PeriodFilters } from "@/components/workspace/period-filters";
import { RecordTable } from "@/components/workspace/record-table";
import { t } from "@/lib/i18n/messages";
import { cashFlowStatement } from "@/lib/ops/service";
import { requireWorkspace } from "@/lib/workspace/access";
import { displayMoney } from "@/lib/workspace/format";
import { getWorkspacePeriod } from "@/lib/workspace/period";

export default async function CashFlowPage({
  searchParams,
}: {
  searchParams: Promise<{ year?: string; month?: string }>;
}) {
  const { company, locale } = await requireWorkspace();
  const period = await getWorkspacePeriod(company.id, await searchParams);
  let rows: Array<Record<string, string>> = [];
  try {
    rows = ((await cashFlowStatement(company.id, period.from, period.to)) ?? []) as Array<Record<string, string>>;
  } catch {
    rows = [];
  }

  return (
    <div className="space-y-6">
      <PageHeader title={t(locale, "cashFlow")} description="Aliran wang dikira daripada baki tunai dan bank yang telah dipos." />
      <PeriodFilters locale={locale} period={period} />
      {rows.length === 0 ? (
        <EmptyState title={t(locale, "emptyTitle")} body={t(locale, "emptyBody")} />
      ) : (
        <RecordTable
          columns={["Bahagian", "Amaun"]}
          rows={rows.map((row) => [row.section, displayMoney(row.amount)])}
        />
      )}
    </div>
  );
}
