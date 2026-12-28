import Link from "next/link";

import { updateCompanyProfileAction } from "@/app/actions/myinvois";
import { ActionForm } from "@/components/workspace/action-form";
import { Denied } from "@/components/workspace/denied";
import { EmptyState } from "@/components/workspace/empty-state";
import { PageHeader } from "@/components/workspace/page-header";
import { ProfileFields } from "@/components/workspace/profile-fields";
import { RecordTable } from "@/components/workspace/record-table";
import { StatusBadge } from "@/components/workspace/status-badge";
import { readServerEnv } from "@/lib/env";
import { COMPANY_PROFILE_FIELDS, buyerProfileIncomplete, companyProfileGaps, credentialConfigured } from "@/lib/myinvois/readiness";
import { createReadClient } from "@/lib/supabase/read";
import { hasPermission, requireWorkspace } from "@/lib/workspace/access";
import { companySelect } from "@/lib/workspace/query";

export default async function MyInvoisSettingsPage() {
  const { session, company } = await requireWorkspace();
  if (!hasPermission(session, "einvoice.read")) {
    return <Denied message="Anda tidak mempunyai kebenaran untuk halaman ini." />;
  }

  const env = readServerEnv();
  const supabase = await createReadClient();
  const [{ data: companyRow }, { data: settings }, submissions, customers, addresses] = await Promise.all([
    supabase.from("companies").select("legal_name, registration_no, tin").eq("id", company.id).maybeSingle(),
    supabase.from("ar_settings").select("*").eq("company_id", company.id).maybeSingle(),
    companySelect<{
      id: string;
      source_type: string;
      environment: string;
      status: string;
      attempt_count: number;
      last_error: string | null;
    }>("ar_myinvois_submissions", "id, source_type, environment, status, attempt_count, last_error", company.id, {
      column: "created_at",
    }),
    companySelect<{ id: string; tin: string | null; registration_no: string | null; phone: string | null }>(
      "customers",
      "id, tin, registration_no, phone",
      company.id,
    ),
    companySelect<{ customer_id: string; address_type: string; line1: string; city: string | null }>(
      "customer_addresses",
      "customer_id, address_type, line1, city",
      company.id,
    ),
  ]);

  const gaps = companyProfileGaps({
    tin: companyRow?.tin,
    registrationNo: companyRow?.registration_no,
    msic: settings?.supplier_msic,
    phone: settings?.supplier_phone,
    activity: settings?.supplier_activity,
    address: settings?.supplier_address_line1,
    city: settings?.supplier_city,
    classification: settings?.default_classification_code,
  });
  const canReadSettings = ["ar.invoice.create", "settings.manage", "einvoice.read"].some((permission) => hasPermission(session, permission));
  const addressed = new Set(
    addresses.filter((row) => row.address_type === "billing" && row.line1?.trim() && row.city?.trim()).map((row) => row.customer_id),
  );
  const incompleteCustomers = customers.filter((row) => buyerProfileIncomplete(row) || !addressed.has(row.id)).length;
  const canEditProfile = hasPermission(session, "settings.manage");
  const sandboxReady = credentialConfigured(env.MYINVOIS_SANDBOX_CLIENT_ID, env.MYINVOIS_SANDBOX_CLIENT_SECRET);
  const productionReady = credentialConfigured(env.MYINVOIS_PRODUCTION_CLIENT_ID, env.MYINVOIS_PRODUCTION_CLIENT_SECRET);

  return (
    <div className="space-y-6">
      <PageHeader
        title="MyInvois"
        description="Halaman ini menyemak kesediaan. Penghantaran langsung ke LHDN kekal dimatikan."
      />
      <RecordTable
        columns={["Semakan", "Status", "Catatan"]}
        rows={[
          ["Persekitaran", env.MYINVOIS_ENVIRONMENT, "Sandbox dan production menggunakan hos berasingan."],
          ["Kelayakan sandbox", sandboxReady ? "Dikonfigurasi" : "Tiada", "Nilai rahsia tidak dipaparkan."],
          ["Kelayakan production", productionReady ? "Dikonfigurasi" : "Tiada", "Nilai rahsia tidak dipaparkan."],
          ["Kunci penyulitan", env.APP_ENCRYPTION_KEY?.trim() ? "Dikonfigurasi" : "Tiada", "APP_ENCRYPTION_KEY untuk menyimpan rahsia."],
          ["Penghantaran langsung", "Dimatikan", "API tempatan hanya beratur dan tidak menghantar dokumen."],
          ["Tandatangan digital", "Belum ada", "Dokumen versi 1.1 memerlukan sijil tandatangan Malaysia."],
          canReadSettings
            ? [
                "Profil syarikat",
                gaps.length === 0 ? "Lengkap" : "Tidak lengkap",
                gaps.length === 0 ? "Medan identiti asas tersedia." : gaps.join(", "),
              ]
            : ["Profil syarikat", "Tidak dapat disemak", "Peranan ini tidak boleh membaca tetapan MyInvois syarikat."],
          [
            "Profil pelanggan",
            incompleteCustomers === 0 ? "Lengkap" : "Tidak lengkap",
            `${incompleteCustomers} pelanggan tanpa TIN, nombor pendaftaran, telefon atau alamat bil.`,
          ],
        ]}
      />
      {hasPermission(session, "ar.customer.read") ? (
        <Link className="text-sm underline" href="/app/customers">Kemas kini profil pelanggan</Link>
      ) : null}
      {canEditProfile ? (
        <section className="space-y-3">
          <h2 className="text-base font-semibold">Profil syarikat MyInvois</h2>
          {settings ? (
            <ActionForm action={updateCompanyProfileAction} submitLabel="Simpan profil syarikat">
              <ProfileFields
                fields={COMPANY_PROFILE_FIELDS}
                values={{
                  tin: companyRow?.tin,
                  registration_no: companyRow?.registration_no,
                  sst_no: settings.supplier_sst_no,
                  phone: settings.supplier_phone,
                  email: settings.supplier_email,
                  address: settings.supplier_address_line1,
                  city: settings.supplier_city,
                  state: settings.supplier_state,
                  postcode: settings.supplier_postcode,
                  msic: settings.supplier_msic,
                  activity: settings.supplier_activity,
                  classification: settings.default_classification_code,
                }}
              />
            </ActionForm>
          ) : (
            <p className="text-sm text-muted-foreground">
              Tetapkan <Link className="underline" href="/app/settings/mappings">pemetaan akaun</Link> dahulu sebelum menyimpan profil MyInvois.
            </p>
          )}
        </section>
      ) : null}
      {submissions.length === 0 ? (
        <EmptyState title="Belum ada penghantaran" body="Tiada dokumen MyInvois direkod untuk syarikat ini." />
      ) : (
        <RecordTable
          columns={["Sumber", "Persekitaran", "Status", "Percubaan", "Ralat"]}
          rows={submissions.map((row) => [
            row.source_type,
            row.environment,
            <StatusBadge key={row.id} status={row.status} />,
            String(row.attempt_count),
            row.last_error ?? "—",
          ])}
        />
      )}
    </div>
  );
}
