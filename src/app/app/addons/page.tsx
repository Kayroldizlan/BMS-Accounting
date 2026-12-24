import { PageHeader } from "@/components/workspace/page-header";
import { t } from "@/lib/i18n/messages";
import { requireWorkspace } from "@/lib/workspace/access";

export default async function AddonsPage() {
  const { locale } = await requireWorkspace();
  return (
    <div className="space-y-6">
      <PageHeader title={t(locale, "addons")} description={t(locale, "inactiveIntegration")} />
      <ul className="list-disc space-y-2 rounded-xl border bg-card p-4 pl-8 text-sm">
        <li>MyInvois langsung memerlukan kelayakan LHDN dan kelulusan persekitaran.</li>
        <li>Kredit WhatsApp dan affiliate tidak diaktifkan.</li>
        <li>Integrasi luaran lain memerlukan konfigurasi tambahan sebelum digunakan.</li>
      </ul>
    </div>
  );
}
