import { createInvoiceAction } from "@/app/actions/ar";
import { ActionForm } from "@/components/workspace/action-form";
import { Field, SelectField } from "@/components/workspace/field";
import { PageHeader } from "@/components/workspace/page-header";
import { t } from "@/lib/i18n/messages";
import { requireWorkspace } from "@/lib/workspace/access";
import { addDays, todayIso } from "@/lib/workspace/format";
import { customerOptions } from "@/lib/workspace/lookups";

export default async function NewInvoicePage() {
  const { company, locale } = await requireWorkspace();
  const customers = await customerOptions(company.id);
  const today = todayIso();

  return (
    <div className="space-y-6">
      <PageHeader title={t(locale, "invoices")} description="Cipta invois draf. Pos dilakukan dari senarai invois." />
      <ActionForm action={createInvoiceAction} submitLabel={t(locale, "save")}>
        <SelectField label="Pelanggan" name="customerId" options={customers} required />
        <Field label="Tarikh invois" name="invoiceDate" type="date" defaultValue={today} required />
        <Field label="Tarikh akhir" name="dueDate" type="date" defaultValue={addDays(today, 30)} required />
        <Field label="Keterangan" name="description" required />
        <Field label="Kuantiti" name="quantity" defaultValue="1" required />
        <Field label="Harga unit" name="unitPrice" required />
      </ActionForm>
    </div>
  );
}
