import { configureMappingsAction } from "@/app/actions/accounting";
import { ActionForm } from "@/components/workspace/action-form";
import { SelectField } from "@/components/workspace/field";
import { PageHeader } from "@/components/workspace/page-header";
import { t } from "@/lib/i18n/messages";
import { createReadClient } from "@/lib/supabase/read";
import { hasPermission, requireWorkspace } from "@/lib/workspace/access";
import { accountOptions } from "@/lib/workspace/lookups";

function selectedAccountId(value: string | null | undefined) {
  return value ?? undefined;
}

export default async function MappingsPage() {
  const { session, company, locale } = await requireWorkspace();
  const can = (permission: string) => hasPermission(session, permission);
  const supabase = await createReadClient();
  const [accounts, arResult, apResult] = await Promise.all([
    accountOptions(company.id),
    supabase
      .from("ar_settings")
      .select(
        "receivable_account_id, revenue_account_id, bank_account_id, cash_account_id, advances_account_id, opening_equity_account_id, tax_account_id",
      )
      .eq("company_id", company.id)
      .maybeSingle(),
    supabase
      .from("ap_settings")
      .select(
        "payable_account_id, advances_account_id, bank_account_id, cash_account_id, opening_equity_account_id, input_tax_account_id",
      )
      .eq("company_id", company.id)
      .maybeSingle(),
  ]);

  if (arResult.error) throw new Error(arResult.error.message);
  if (apResult.error) throw new Error(apResult.error.message);

  const ar = arResult.data;
  const ap = apResult.data;

  return (
    <div className="space-y-6">
      <PageHeader title={t(locale, "mappings")} description="Pemetaan ini digunakan oleh fungsi pos AR dan AP. UI tidak mengepos jurnal." />
      <ActionForm action={configureMappingsAction} allowed={can("settings.manage")} submitLabel={t(locale, "save")}>
        <SelectField
          label="Penghutang"
          name="receivable"
          options={accounts}
          defaultValue={selectedAccountId(ar?.receivable_account_id)}
          required
        />
        <SelectField
          label="Hasil"
          name="revenue"
          options={accounts}
          defaultValue={selectedAccountId(ar?.revenue_account_id)}
          required
        />
        <SelectField
          label="Bank"
          name="bank"
          options={accounts}
          defaultValue={selectedAccountId(ar?.bank_account_id ?? ap?.bank_account_id)}
          required
        />
        <SelectField
          label="Tunai"
          name="cash"
          options={accounts}
          defaultValue={selectedAccountId(ar?.cash_account_id ?? ap?.cash_account_id)}
        />
        <SelectField
          label="Pendahuluan pelanggan"
          name="arAdvances"
          options={accounts}
          defaultValue={selectedAccountId(ar?.advances_account_id)}
          required
        />
        <SelectField
          label="Pemiutang"
          name="payable"
          options={accounts}
          defaultValue={selectedAccountId(ap?.payable_account_id)}
          required
        />
        <SelectField
          label="Pendahuluan pembekal"
          name="apAdvances"
          options={accounts}
          defaultValue={selectedAccountId(ap?.advances_account_id)}
          required
        />
        <SelectField
          label="Ekuiti pembukaan"
          name="openingEquity"
          options={accounts}
          defaultValue={selectedAccountId(ar?.opening_equity_account_id ?? ap?.opening_equity_account_id)}
          required
        />
        <SelectField
          label="Cukai output"
          name="outputTax"
          options={accounts}
          defaultValue={selectedAccountId(ar?.tax_account_id)}
        />
        <SelectField
          label="Cukai input"
          name="inputTax"
          options={accounts}
          defaultValue={selectedAccountId(ap?.input_tax_account_id)}
        />
      </ActionForm>
    </div>
  );
}
