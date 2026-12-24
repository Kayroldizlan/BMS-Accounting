import Link from "next/link";

import { PageHeader } from "@/components/workspace/page-header";
import { Card, CardDescription, CardHeader, CardTitle } from "@/components/ui/card";
import { t } from "@/lib/i18n/messages";
import { requireWorkspace } from "@/lib/workspace/access";
import { companyCount } from "@/lib/workspace/query";

export default async function InventoryHubPage() {
  const { company, locale } = await requireWorkspace();
  const products = await companyCount("products", company.id);
  return (
    <div className="space-y-6">
      <PageHeader title={t(locale, "inventory")} description="Stok dikemas kini melalui pergerakan yang dipos. Penerimaan barang AP tidak menambah kuantiti stok secara automatik." />
      <p className="text-sm text-muted-foreground">{products} produk</p>
      <div className="grid gap-4 md:grid-cols-2">
        <Link href="/app/inventory/products"><Card><CardHeader><CardTitle>{t(locale, "products")}</CardTitle><CardDescription>Induk produk dan servis</CardDescription></CardHeader></Card></Link>
        <Link href="/app/inventory/stock"><Card><CardHeader><CardTitle>{t(locale, "stock")}</CardTitle><CardDescription>Masuk, keluar dan pelarasan</CardDescription></CardHeader></Card></Link>
      </div>
    </div>
  );
}
