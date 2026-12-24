import { PageHeader } from "@/components/workspace/page-header";
import { t } from "@/lib/i18n/messages";
import { requireWorkspace } from "@/lib/workspace/access";

export default async function SubscriptionPage() {
  const { locale } = await requireWorkspace();
  return (
    <div className="space-y-6">
      <PageHeader title={t(locale, "subscription")} description={t(locale, "inactiveIntegration")} />
      <p className="rounded-xl border bg-card p-4 text-sm">
        Tiada gerbang pembayaran atau pelan langganan disambungkan. Halaman ini tidak mensimulasikan langganan berbayar.
      </p>
    </div>
  );
}
