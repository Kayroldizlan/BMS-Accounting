import { configureMappingsAction } from "@/app/actions/accounting";
import { ActionForm } from "@/components/workspace/action-form";
import { SelectField } from "@/components/workspace/field";
import { PageHeader } from "@/components/workspace/page-header";
import { t } from "@/lib/i18n/messages";
import { requireWorkspace } from "@/lib/workspace/access";
import { accountOptions } from "@/lib/workspace/lookups";

export default async function MappingsPage() {
  const { company, locale } = await requireWorkspace();
  const accounts = await accountOptions(company.id);

  return (
    <div className="space-y-6">
      <PageHeader title={t(locale, "mappings")} description="Pemetaan ini digunakan oleh fungsi pos AR dan AP. UI tidak mengepos jurnal." />
      <ActionForm action={configureMappingsAction} submitLabel={t(locale, "save")}>
        <SelectField label="Penghutang" name="receivable" options={accounts} required />
        <SelectField label="Hasil" name="revenue" options={accounts} required />
        <SelectField label="Bank" name="bank" options={accounts} required />
        <SelectField label="Tunai" name="cash" options={accounts} />
        <SelectField label="Pendahuluan pelanggan" name="arAdvances" options={accounts} required />
        <SelectField label="Pemiutang" name="payable" options={accounts} required />
        <SelectField label="Pendahuluan pembekal" name="apAdvances" options={accounts} required />
        <SelectField label="Ekuiti pembukaan" name="openingEquity" options={accounts} required />
        <SelectField label="Cukai output" name="outputTax" options={accounts} />
        <SelectField label="Cukai input" name="inputTax" options={accounts} />
      </ActionForm>
    </div>
  );
}
