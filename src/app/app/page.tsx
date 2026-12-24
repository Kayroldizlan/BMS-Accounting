import Link from "next/link";

import { EmptyState } from "@/components/workspace/empty-state";
import { PageHeader } from "@/components/workspace/page-header";
import { PeriodFilters } from "@/components/workspace/period-filters";
import { Button } from "@/components/ui/button";
import { Card, CardDescription, CardHeader, CardTitle } from "@/components/ui/card";
import { formatMoney, parseMoney } from "@/lib/accounting/money";
import { trialBalance } from "@/lib/accounting/service";
import { apAging } from "@/lib/ap/service";
import { arAging } from "@/lib/ar/service";
import { t } from "@/lib/i18n/messages";
import { createReadClient } from "@/lib/supabase/read";
import { hasPermission, requireWorkspace } from "@/lib/workspace/access";
import { displayMoney } from "@/lib/workspace/format";
import { getWorkspacePeriod } from "@/lib/workspace/period";
import { companyCount } from "@/lib/workspace/query";

export default async function AppHomePage({
  searchParams,
}: {
  searchParams: Promise<{ year?: string; month?: string }>;
}) {
  const { session, company, locale } = await requireWorkspace();
  const params = await searchParams;
  const period = await getWorkspacePeriod(params);
  const supabase = await createReadClient();

  const [{ count: accountCount }, { data: years }, customerCount, invoiceCount, billCount] = await Promise.all([
    supabase.from("chart_of_accounts").select("id", { count: "exact", head: true }).eq("company_id", company.id),
    supabase.from("fiscal_years").select("id, label, starts_on, ends_on").eq("company_id", company.id).order("starts_on"),
    companyCount("customers", company.id),
    companyCount("sales_invoices", company.id),
    companyCount("supplier_bills", company.id),
  ]);

  let receivable = "0";
  let payable = "0";
  let trialDebit = "0";
  let trialCredit = "0";

  if (hasPermission(session, "ar.aging.read")) {
    try {
      const rows = (await arAging(company.id, period.to)) as Array<{ functional_outstanding?: string; total_outstanding?: string }>;
      receivable = formatMoney(
        rows.reduce((sum, row) => sum + parseMoney(String(row.functional_outstanding ?? row.total_outstanding ?? "0")), 0n),
      );
    } catch {
      receivable = "0";
    }
  }

  if (hasPermission(session, "ap.report.read")) {
    try {
      const rows = (await apAging(company.id, period.to)) as Array<{ net_ap_exposure?: string; functional_outstanding?: string }>;
      payable = formatMoney(
        rows.reduce((sum, row) => sum + parseMoney(String(row.net_ap_exposure ?? row.functional_outstanding ?? "0")), 0n),
      );
    } catch {
      payable = "0";
    }
  }

  if (hasPermission(session, "report.read")) {
    try {
      const rows = (await trialBalance({ companyId: company.id, asOf: period.to })) as Array<{
        closing_debit?: string;
        closing_credit?: string;
      }>;
      trialDebit = formatMoney(rows.reduce((sum, row) => sum + parseMoney(String(row.closing_debit ?? "0")), 0n));
      trialCredit = formatMoney(rows.reduce((sum, row) => sum + parseMoney(String(row.closing_credit ?? "0")), 0n));
    } catch {
      trialDebit = "0";
      trialCredit = "0";
    }
  }

  const needsChart = (accountCount ?? 0) === 0;
  const needsYear = (years ?? []).length === 0;
  const hasActivity = customerCount + invoiceCount + billCount > 0 || trialDebit !== "0.0000";

  return (
    <div className="space-y-6">
      <PageHeader
        title={t(locale, "dashboard")}
        description={`${company.legalName} · ${period.yearLabel} · ${period.from} – ${period.to}`}
      />
      <PeriodFilters locale={locale} period={period} />

      {needsChart || needsYear ? (
        <Card>
          <CardHeader>
            <CardTitle>{t(locale, "overview")}</CardTitle>
            <CardDescription>
              {needsChart ? t(locale, "onboardingChart") : t(locale, "onboardingYear")}
            </CardDescription>
          </CardHeader>
          <div className="flex flex-wrap gap-2 px-4 pb-4">
            {needsChart ? (
              <Button asChild>
                <Link href="/app/settings/accounts">{t(locale, "setupChart")}</Link>
              </Button>
            ) : null}
            {needsYear ? (
              <Button asChild variant="outline">
                <Link href="/app/settings/fiscal-years">{t(locale, "setupYear")}</Link>
              </Button>
            ) : null}
          </div>
        </Card>
      ) : null}

      <div className="grid gap-4 md:grid-cols-2 xl:grid-cols-4">
        <SummaryCard title={t(locale, "customers")} value={String(customerCount)} />
        <SummaryCard title={t(locale, "invoices")} value={String(invoiceCount)} />
        <SummaryCard title={t(locale, "receivables")} value={displayMoney(receivable)} />
        <SummaryCard title={t(locale, "payables")} value={displayMoney(payable)} />
      </div>

      <div className="grid gap-4 md:grid-cols-2">
        <SummaryCard title={`${t(locale, "trialBalance")} debit`} value={displayMoney(trialDebit)} />
        <SummaryCard title={`${t(locale, "trialBalance")} kredit`} value={displayMoney(trialCredit)} />
      </div>

      {!hasActivity ? (
        <EmptyState title={t(locale, "emptyTitle")} body={t(locale, "emptyBody")} />
      ) : null}

      <div className="space-y-2">
        <h2 className="text-sm font-medium">{t(locale, "quickActions")}</h2>
        <div className="flex flex-wrap gap-2">
          <Button asChild variant="outline"><Link href="/app/sales/invoices/new">{t(locale, "invoices")}</Link></Button>
          <Button asChild variant="outline"><Link href="/app/receipts">{t(locale, "receipts")}</Link></Button>
          <Button asChild variant="outline"><Link href="/app/purchases/bills">{t(locale, "bills")}</Link></Button>
          <Button asChild variant="outline"><Link href="/app/expenses">{t(locale, "expenses")}</Link></Button>
          <Button asChild variant="outline"><Link href="/app/reports">{t(locale, "reports")}</Link></Button>
        </div>
      </div>
    </div>
  );
}

function SummaryCard({ title, value }: { title: string; value: string }) {
  return (
    <Card>
      <CardHeader>
        <CardDescription>{title}</CardDescription>
        <CardTitle>{value}</CardTitle>
      </CardHeader>
    </Card>
  );
}
