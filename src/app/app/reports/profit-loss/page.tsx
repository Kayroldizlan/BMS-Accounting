import { EmptyState } from "@/components/workspace/empty-state";
import { PageHeader } from "@/components/workspace/page-header";
import { PeriodFilters } from "@/components/workspace/period-filters";
import { RecordTable } from "@/components/workspace/record-table";
import { t } from "@/lib/i18n/messages";
import { loadProfitAndLoss } from "@/lib/accounting/load-posted-statements";
import { requireWorkspace } from "@/lib/workspace/access";
import { displayMoney } from "@/lib/workspace/format";
import { getWorkspacePeriod } from "@/lib/workspace/period";

export default async function ProfitLossPage({
  searchParams,
}: {
  searchParams: Promise<{ year?: string; month?: string }>;
}) {
  const { company, locale } = await requireWorkspace();
  const period = await getWorkspacePeriod(company.id, await searchParams);
  let rows: Array<{ account_code: string; account_name: string; category: string; amount: string }> = [];
  let failed = false;
  try {
    rows = await loadProfitAndLoss(company.id, period.from, period.to);
  } catch {
    failed = true;
  }
  const visible = rows.filter((row) => row.amount && row.amount !== "0" && row.amount !== "0.0000");

  return (
    <div className="space-y-6">
      <PageHeader title={t(locale, "profitLoss")} description={`${period.from} – ${period.to}`} />
      <PeriodFilters locale={locale} period={period} />
      {failed ? (
        <EmptyState title="Laporan tidak dapat dimuatkan" body="Semak kebenaran laporan dan cuba semula." />
      ) : visible.length === 0 ? (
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
