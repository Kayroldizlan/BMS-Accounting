import { createAccountAction, ensureChartAction } from "@/app/actions/accounting";
import { ActionForm } from "@/components/workspace/action-form";
import { EmptyState } from "@/components/workspace/empty-state";
import { Field, SelectField } from "@/components/workspace/field";
import { PageHeader } from "@/components/workspace/page-header";
import { RecordTable } from "@/components/workspace/record-table";
import { createReadClient } from "@/lib/supabase/read";
import { t } from "@/lib/i18n/messages";
import { hasPermission, requireWorkspace } from "@/lib/workspace/access";
import { companySelect } from "@/lib/workspace/query";

export default async function AccountsPage() {
  const { session, company, locale } = await requireWorkspace();
  const can = (permission: string) => hasPermission(session, permission);
  const supabase = await createReadClient();
  const [rows, types] = await Promise.all([
    companySelect<{ id: string; code: string; name: string; account_type_code: string; is_postable: boolean }>(
      "chart_of_accounts",
      "id, code, name, account_type_code, is_postable",
      company.id,
      { column: "code", ascending: true },
    ),
    supabase.from("account_types").select("code, name").order("code"),
  ]);

  return (
    <div className="space-y-6">
      <PageHeader title={t(locale, "accounts")} description="Carta akaun syarikat aktif. Akaun lalai boleh disediakan sekali." />
      <ActionForm action={ensureChartAction} allowed={can("account.manage")} submitLabel={t(locale, "setupChart")}>
        <p className="text-sm text-muted-foreground">Cipta carta lalai Malaysia jika belum ada, kemudian petakan AR/AP.</p>
      </ActionForm>
      <ActionForm action={createAccountAction} allowed={can("account.manage")} submitLabel={t(locale, "create")}>
        <Field label="Kod" name="code" required />
        <Field label="Nama" name="name" required />
        <SelectField label="Jenis" name="accountTypeCode" options={(types.data ?? []).map((type) => ({ value: type.code, label: type.name }))} required />
      </ActionForm>
      {rows.length === 0 ? (
        <EmptyState title={t(locale, "emptyTitle")} body={t(locale, "onboardingChart")} />
      ) : (
        <RecordTable
          columns={["Kod", "Nama", "Jenis"]}
          rows={rows.map((row) => [row.code, row.name, row.account_type_code])}
        />
      )}
    </div>
  );
}
