import Link from "next/link";

import { PageHeader } from "@/components/workspace/page-header";
import { Card, CardDescription, CardHeader, CardTitle } from "@/components/ui/card";
import { t } from "@/lib/i18n/messages";
import { requireWorkspace } from "@/lib/workspace/access";

export default async function PurchasesHubPage() {
  const { locale } = await requireWorkspace();
  const links = [
    ["/app/purchases/requisitions", t(locale, "requisitions")],
    ["/app/purchases/orders", t(locale, "purchaseOrders")],
    ["/app/purchases/receipts", t(locale, "goodsReceipts")],
    ["/app/purchases/bills", t(locale, "bills")],
    ["/app/purchases/adjustments", t(locale, "adjustments")],
    ["/app/purchases/payments", t(locale, "payments")],
  ] as const;

  return (
    <div className="space-y-6">
      <PageHeader title={t(locale, "purchases")} description="Penerimaan barang mengemas kini kuantiti pesanan sahaja dan tidak mencipta jurnal." />
      <div className="grid gap-4 md:grid-cols-2">
        {links.map(([href, title]) => (
          <Link key={href} href={href}>
            <Card><CardHeader><CardTitle>{title}</CardTitle><CardDescription>Buka modul</CardDescription></CardHeader></Card>
          </Link>
        ))}
      </div>
    </div>
  );
}
