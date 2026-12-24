import Link from "next/link";

import { PageHeader } from "@/components/workspace/page-header";
import { Card, CardDescription, CardHeader, CardTitle } from "@/components/ui/card";
import { t } from "@/lib/i18n/messages";
import { requireWorkspace } from "@/lib/workspace/access";

export default async function MasterDataPage() {
  const { locale } = await requireWorkspace();
  const links = [
    ["/app/settings/company", t(locale, "company")],
    ["/app/settings/branches", t(locale, "branches")],
    ["/app/settings/accounts", t(locale, "accounts")],
    ["/app/settings/fiscal-years", t(locale, "fiscalYears")],
    ["/app/customers", t(locale, "customers")],
    ["/app/suppliers", t(locale, "suppliers")],
    ["/app/inventory/products", t(locale, "products")],
  ] as const;

  return (
    <div className="space-y-6">
      <PageHeader title={t(locale, "masterData")} description="Data induk syarikat, cawangan, akaun, pihak dan produk." />
      <div className="grid gap-4 md:grid-cols-2">
        {links.map(([href, title]) => (
          <Link key={href} href={href}>
            <Card><CardHeader><CardTitle>{title}</CardTitle><CardDescription>Buka rekod induk</CardDescription></CardHeader></Card>
          </Link>
        ))}
      </div>
    </div>
  );
}
