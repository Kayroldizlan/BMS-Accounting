import Link from "next/link";

import { PageHeader } from "@/components/workspace/page-header";
import { Card, CardDescription, CardHeader, CardTitle } from "@/components/ui/card";
import { t } from "@/lib/i18n/messages";
import { requireWorkspace } from "@/lib/workspace/access";

export default async function PayablesPage() {
  const { locale } = await requireWorkspace();
  return (
    <div className="space-y-6">
      <PageHeader title={t(locale, "payables")} description="Penyata dan penuaan pembekal dikira daripada dokumen yang telah dipos." />
      <div className="grid gap-4 md:grid-cols-2">
        <Link href="/app/payables/statements"><Card><CardHeader><CardTitle>{t(locale, "statements")}</CardTitle><CardDescription>Penyata pembekal</CardDescription></CardHeader></Card></Link>
        <Link href="/app/payables/aging"><Card><CardHeader><CardTitle>{t(locale, "aging")}</CardTitle><CardDescription>Penuaan pemiutang</CardDescription></CardHeader></Card></Link>
      </div>
    </div>
  );
}
