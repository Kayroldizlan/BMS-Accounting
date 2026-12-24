import Link from "next/link";

import { PageHeader } from "@/components/workspace/page-header";
import { Card, CardDescription, CardHeader, CardTitle } from "@/components/ui/card";
import { t } from "@/lib/i18n/messages";
import { requireWorkspace } from "@/lib/workspace/access";
import { companyCount } from "@/lib/workspace/query";

export default async function SalesHubPage() {
  const { company, locale } = await requireWorkspace();
  const [quotations, orders, invoices] = await Promise.all([
    companyCount("sales_quotations", company.id),
    companyCount("sales_orders", company.id),
    companyCount("sales_invoices", company.id),
  ]);

  const cards = [
    { href: "/app/sales/quotations", title: t(locale, "quotations"), value: quotations },
    { href: "/app/sales/orders", title: t(locale, "salesOrders"), value: orders },
    { href: "/app/sales/invoices", title: t(locale, "invoices"), value: invoices },
    { href: "/app/sales/cash", title: t(locale, "cashSales"), value: null },
  ];

  return (
    <div className="space-y-6">
      <PageHeader title={t(locale, "sales")} description="Aliran sebut harga, pesanan, invois dan jualan tunai." />
      <div className="grid gap-4 md:grid-cols-2">
        {cards.map((card) => (
          <Link key={card.href} href={card.href}>
            <Card>
              <CardHeader>
                <CardTitle>{card.title}</CardTitle>
                <CardDescription>{card.value === null ? "Buka modul" : `${card.value} rekod`}</CardDescription>
              </CardHeader>
            </Card>
          </Link>
        ))}
      </div>
    </div>
  );
}
