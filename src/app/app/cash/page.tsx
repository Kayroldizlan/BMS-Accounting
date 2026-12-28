import { EmptyState } from "@/components/workspace/empty-state";
import { PageHeader } from "@/components/workspace/page-header";
import { PeriodFilters } from "@/components/workspace/period-filters";
import { RecordTable } from "@/components/workspace/record-table";
import { generalLedger } from "@/lib/accounting/service";
import { t } from "@/lib/i18n/messages";
import { createReadClient } from "@/lib/supabase/read";
import { requireWorkspace } from "@/lib/workspace/access";
import { displayMoney } from "@/lib/workspace/format";
import { getWorkspacePeriod } from "@/lib/workspace/period";

export default async function CashBookPage({
  searchParams,
}: {
  searchParams: Promise<{ year?: string; month?: string }>;
}) {
  const { company, locale } = await requireWorkspace();
  const period = await getWorkspacePeriod(company.id, await searchParams);
  const supabase = await createReadClient();
  const { data: settings } = await supabase.from("ops_settings").select("cash_account_id, bank_account_id").eq("company_id", company.id).maybeSingle();
  let rows: Array<Record<string, string>> = [];
  if (settings) {
    try {
      const cash = ((await generalLedger({ companyId: company.id, accountId: settings.cash_account_id, from: period.from, to: period.to })) ?? []) as Array<Record<string, string>>;
      const bank = ((await generalLedger({ companyId: company.id, accountId: settings.bank_account_id, from: period.from, to: period.to })) ?? []) as Array<Record<string, string>>;
      rows = [...cash, ...bank];
    } catch {
      rows = [];
    }
  }

  return (
    <div className="space-y-6">
      <PageHeader title={t(locale, "cashBank")} description="Buku tunai dan bank dibaca daripada lejar yang telah dipos." />
      <PeriodFilters locale={locale} period={period} />
      {rows.length === 0 ? (
        <EmptyState title={t(locale, "emptyTitle")} body={t(locale, "emptyBody")} />
      ) : (
        <RecordTable
          columns={["Akaun", "Tarikh", "Jurnal", "Debit", "Kredit", "Baki"]}
          rows={rows.map((row) => [
            `${row.account_code} ${row.account_name}`,
            row.journal_date,
            row.journal_number,
            displayMoney(row.debit),
            displayMoney(row.credit),
            displayMoney(row.closing_balance),
          ])}
        />
      )}
    </div>
  );
}
