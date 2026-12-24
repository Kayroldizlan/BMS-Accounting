import Link from "next/link";

import { PageHeader } from "@/components/workspace/page-header";
import { Card, CardDescription, CardHeader, CardTitle } from "@/components/ui/card";
import { t } from "@/lib/i18n/messages";
import { requireWorkspace } from "@/lib/workspace/access";

export default async function ReportsHubPage() {
  const { locale } = await requireWorkspace();
  const links = [
    ["/app/reports/profit-loss", t(locale, "profitLoss")],
    ["/app/reports/trial-balance", t(locale, "trialBalance")],
    ["/app/reports/balance-sheet", t(locale, "balanceSheet")],
    ["/app/reports/ledger", t(locale, "ledger")],
    ["/app/reports/cash-flow", t(locale, "cashFlow")],
    ["/app/reports/cash-book", t(locale, "cashBook")],
    ["/app/reports/e-filing", t(locale, "eFiling")],
  ] as const;

  return (
    <div className="space-y-6">
      <PageHeader title={t(locale, "reports")} description="Semua laporan dikira daripada jurnal yang telah dipos." />
      <div className="grid gap-4 md:grid-cols-2">
        {links.map(([href, title]) => (
          <Link key={href} href={href}>
            <Card><CardHeader><CardTitle>{title}</CardTitle><CardDescription>Buka laporan</CardDescription></CardHeader></Card>
          </Link>
        ))}
      </div>
    </div>
  );
}
