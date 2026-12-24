import { PageHeader } from "@/components/workspace/page-header";
import { t } from "@/lib/i18n/messages";
import { requireWorkspace } from "@/lib/workspace/access";

export default async function EFilingPage() {
  const { locale } = await requireWorkspace();
  return (
    <div className="space-y-6">
      <PageHeader title={t(locale, "eFiling")} description={t(locale, "inactiveIntegration")} />
      <p className="rounded-xl border bg-card p-4 text-sm">
        Penghantaran e-filing dan MyInvois langsung tidak diaktifkan. Baris gilir MyInvois sedia ada hanya merekod status dalaman.
      </p>
    </div>
  );
}
