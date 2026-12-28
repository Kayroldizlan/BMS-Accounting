import { EmptyState } from "@/components/workspace/empty-state";
import { PageHeader } from "@/components/workspace/page-header";
import { PeriodFilters } from "@/components/workspace/period-filters";
import { RecordTable } from "@/components/workspace/record-table";
import { apAging } from "@/lib/ap/service";
import { t } from "@/lib/i18n/messages";
import { requireWorkspace } from "@/lib/workspace/access";
import { displayMoney } from "@/lib/workspace/format";
import { getWorkspacePeriod } from "@/lib/workspace/period";

export default async function ApAgingPage({
  searchParams,
}: {
  searchParams: Promise<{ year?: string; month?: string }>;
}) {
  const { company, locale } = await requireWorkspace();
  const period = await getWorkspacePeriod(company.id, await searchParams);
  let rows: Array<Record<string, string>> = [];
  try {
    rows = ((await apAging(company.id, period.to)) ?? []) as Array<Record<string, string>>;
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
          columns={["Pembekal", "Kasar", "Kredit", "Pendedahan bersih"]}
          rows={rows.map((row) => [
            row.supplier_code,
            displayMoney(row.gross_outstanding ?? row.total_outstanding),
            displayMoney(row.unallocated_credits ?? "0"),
            displayMoney(row.net_ap_exposure ?? row.functional_outstanding),
          ])}
        />
      )}
    </div>
  );
}
