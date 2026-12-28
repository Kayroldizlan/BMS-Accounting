import { EmptyState } from "@/components/workspace/empty-state";
import { PageHeader } from "@/components/workspace/page-header";
import { PeriodFilters } from "@/components/workspace/period-filters";
import { RecordTable } from "@/components/workspace/record-table";
import { generalLedger } from "@/lib/accounting/service";
import { t } from "@/lib/i18n/messages";
import { requireWorkspace } from "@/lib/workspace/access";
import { displayMoney } from "@/lib/workspace/format";
import { accountOptions } from "@/lib/workspace/lookups";
import { getWorkspacePeriod } from "@/lib/workspace/period";

export default async function LedgerPage({
  searchParams,
}: {
  searchParams: Promise<{ year?: string; month?: string; accountId?: string }>;
}) {
  const { company, locale } = await requireWorkspace();
  const params = await searchParams;
  const period = await getWorkspacePeriod(company.id, params);
  const accounts = await accountOptions(company.id);
  let rows: Array<Record<string, string>> = [];
  try {
    rows = ((await generalLedger({
      companyId: company.id,
      accountId: params.accountId,
      from: period.from,
      to: period.to,
    })) ?? []) as Array<Record<string, string>>;
  } catch {
    rows = [];
  }

  return (
    <div className="space-y-6">
      <PageHeader title={t(locale, "ledger")} description={`${period.from} – ${period.to}`} />
      <PeriodFilters locale={locale} period={period} />
      <form className="flex gap-2">
        <select name="accountId" defaultValue={params.accountId} className="h-8 rounded-lg border px-2 text-sm">
          <option value="">Semua akaun</option>
          {accounts.map((account) => (
            <option key={account.value} value={account.value}>{account.label}</option>
          ))}
        </select>
        <button className="h-8 rounded-lg border px-3 text-sm" type="submit">Papar</button>
      </form>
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
