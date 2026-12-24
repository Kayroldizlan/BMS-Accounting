import Link from "next/link";

import { PageHeader } from "@/components/workspace/page-header";
import { Card, CardDescription, CardHeader, CardTitle } from "@/components/ui/card";
import { t } from "@/lib/i18n/messages";
import { requireWorkspace } from "@/lib/workspace/access";

export default async function ReceivablesPage() {
  const { locale } = await requireWorkspace();
  return (
    <div className="space-y-6">
      <PageHeader title={t(locale, "receivables")} description="Penyata dan penuaan dikira daripada dokumen yang telah dipos." />
      <div className="grid gap-4 md:grid-cols-2">
        <Link href="/app/receivables/statements"><Card><CardHeader><CardTitle>{t(locale, "statements")}</CardTitle><CardDescription>Penyata pelanggan</CardDescription></CardHeader></Card></Link>
        <Link href="/app/receivables/aging"><Card><CardHeader><CardTitle>{t(locale, "aging")}</CardTitle><CardDescription>Penuaan penghutang</CardDescription></CardHeader></Card></Link>
      </div>
    </div>
  );
}
