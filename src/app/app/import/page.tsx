import { confirmImportAction, previewImportAction } from "@/app/actions/import";
import { ActionForm } from "@/components/workspace/action-form";
import { PageHeader } from "@/components/workspace/page-header";
import { SelectField } from "@/components/workspace/field";
import { t } from "@/lib/i18n/messages";
import { hasPermission, requireWorkspace } from "@/lib/workspace/access";

export default async function ImportPage() {
  const { session, locale } = await requireWorkspace();
  const can = (permission: string) => hasPermission(session, permission);
  return (
    <div className="space-y-6">
      <PageHeader title={t(locale, "importData")} description="Tampal CSV dengan pengepala code,name. Pratonton tidak menyimpan rekod." />
      <ActionForm action={previewImportAction} submitLabel={t(locale, "preview")}>
        <SelectField
          label="Jenis"
          name="kind"
          options={[
            { value: "customers", label: "Pelanggan" },
            { value: "suppliers", label: "Pembekal" },
            { value: "products", label: "Produk" },
          ]}
        />
        <label className="grid gap-1.5 text-sm">
          CSV
          <textarea name="csv" required className="min-h-40 rounded-lg border p-2 font-mono text-xs" placeholder={"code,name\nC001,Contoh"} />
        </label>
      </ActionForm>
      <ActionForm action={confirmImportAction} allowed={can("ar.customer.create")} submitLabel={t(locale, "confirmImport")}>
        <SelectField
          label="Jenis"
          id="importKindSecond"
          name="kind"
          options={[
            { value: "customers", label: "Pelanggan" },
            { value: "suppliers", label: "Pembekal" },
            { value: "products", label: "Produk" },
          ]}
        />
        <label className="grid gap-1.5 text-sm">
          CSV
          <textarea name="csv" required className="min-h-40 rounded-lg border p-2 font-mono text-xs" />
        </label>
      </ActionForm>
    </div>
  );
}
