import { EmptyState } from "@/components/workspace/empty-state";
import { PageHeader } from "@/components/workspace/page-header";
import { PeriodFilters } from "@/components/workspace/period-filters";
import { RecordTable } from "@/components/workspace/record-table";
import { trialBalance } from "@/lib/accounting/service";
import { t } from "@/lib/i18n/messages";
import { requireWorkspace } from "@/lib/workspace/access";
import { displayMoney } from "@/lib/workspace/format";
import { getWorkspacePeriod } from "@/lib/workspace/period";

export default async function TrialBalancePage({
  searchParams,
}: {
  searchParams: Promise<{ year?: string; month?: string }>;
}) {
  const { company, locale } = await requireWorkspace();
  const period = await getWorkspacePeriod(company.id, await searchParams);
  let rows: Array<Record<string, string>> = [];
  try {
    rows = ((await trialBalance({ companyId: company.id, asOf: period.to })) ?? []) as Array<Record<string, string>>;
  } catch {
    rows = [];
  }

  return (
    <div className="space-y-6">
      <PageHeader title={t(locale, "trialBalance")} description={`Setakat ${period.to}`} />
      <PeriodFilters locale={locale} period={period} />
      {rows.length === 0 ? (
        <EmptyState title={t(locale, "emptyTitle")} body={t(locale, "emptyBody")} />
      ) : (
        <RecordTable
          columns={["Kod", "Akaun", "Debit", "Kredit"]}
          rows={rows.map((row) => [row.account_code, row.account_name, displayMoney(row.closing_debit), displayMoney(row.closing_credit)])}
        />
      )}
    </div>
  );
}
