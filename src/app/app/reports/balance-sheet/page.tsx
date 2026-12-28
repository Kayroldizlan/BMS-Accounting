import { EmptyState } from "@/components/workspace/empty-state";
import { PageHeader } from "@/components/workspace/page-header";
import { PeriodFilters } from "@/components/workspace/period-filters";
import { RecordTable } from "@/components/workspace/record-table";
import { currentEarnings } from "@/lib/accounting/current-earnings";
import { formatMoney } from "@/lib/accounting/money";
import { t } from "@/lib/i18n/messages";
import { loadBalanceSheet, loadProfitAndLoss } from "@/lib/accounting/load-posted-statements";
import { requireWorkspace } from "@/lib/workspace/access";
import { displayMoney } from "@/lib/workspace/format";
import { getWorkspacePeriod, loadCompanyFiscalYears } from "@/lib/workspace/period";

function nonzero(value: string | undefined) {
  return Boolean(value && value !== "0" && value !== "0.0000");
}

export default async function BalanceSheetPage({
  searchParams,
}: {
  searchParams: Promise<{ year?: string; month?: string }>;
}) {
  const { company, locale } = await requireWorkspace();
  const period = await getWorkspacePeriod(company.id, await searchParams);
  const years = await loadCompanyFiscalYears(company.id);
  const yearStart = years.find((year) => year.startYear === period.startYear)?.startsOn ?? period.from;
  let rows: Array<Record<string, string>> = [];
  let earnings = "0.0000";
  let failed = false;
  try {
    const [sheet, profit] = await Promise.all([
      loadBalanceSheet(company.id, period.to),
      loadProfitAndLoss(company.id, yearStart, period.to),
    ]);
    rows = (sheet ?? []) as Array<Record<string, string>>;
    earnings = formatMoney(currentEarnings((profit ?? []) as Array<Record<string, string>>));
  } catch {
    rows = [];
    failed = true;
  }
  const visible = rows.filter((row) => nonzero(row.amount));
  if (nonzero(earnings)) {
    visible.push({
      account_code: "",
      account_name: "Untung/(rugi) semasa",
      category: "equity",
      amount: earnings,
    });
  }

  return (
    <div className="space-y-6">
      <PageHeader
        title={t(locale, "balanceSheet")}
        description={`Setakat ${period.to}. Untung atau rugi semasa dikira dari ${yearStart}.`}
      />
      <PeriodFilters locale={locale} period={period} />
      {failed ? (
        <EmptyState title="Laporan tidak dapat dimuatkan" body="Semak kebenaran laporan dan cuba semula." />
      ) : visible.length === 0 ? (
        <EmptyState title={t(locale, "emptyTitle")} body={t(locale, "emptyBody")} />
      ) : (
        <RecordTable
          columns={["Kod", "Akaun", "Kategori", "Amaun"]}
          rows={visible.map((row) => [row.account_code || "—", row.account_name, row.category, displayMoney(row.amount)])}
        />
      )}
    </div>
  );
}
