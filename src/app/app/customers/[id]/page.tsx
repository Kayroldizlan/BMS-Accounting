import Link from "next/link";
import { notFound } from "next/navigation";

import { updateCustomerProfileAction } from "@/app/actions/myinvois";
import { ActionForm } from "@/components/workspace/action-form";
import { Denied } from "@/components/workspace/denied";
import { PageHeader } from "@/components/workspace/page-header";
import { ProfileFields } from "@/components/workspace/profile-fields";
import { RecordTable } from "@/components/workspace/record-table";
import { CUSTOMER_PROFILE_FIELDS } from "@/lib/myinvois/readiness";
import { createReadClient } from "@/lib/supabase/read";
import { hasPermission, permissionMessage, requireWorkspace } from "@/lib/workspace/access";

export default async function CustomerProfilePage({ params }: { params: Promise<{ id: string }> }) {
  const { session, company } = await requireWorkspace();
  if (!hasPermission(session, "ar.customer.read")) return <Denied message={await permissionMessage()} />;
  const { id } = await params;
  const supabase = await createReadClient();
  const [{ data: customer }, { data: address }] = await Promise.all([
    supabase
      .from("customers")
      .select("id, customer_code, name, tin, registration_no, sst_registration_no, phone, email")
      .eq("company_id", company.id)
      .eq("id", id)
      .maybeSingle(),
    supabase
      .from("customer_addresses")
      .select("line1, city, state, postcode")
      .eq("company_id", company.id)
      .eq("customer_id", id)
      .eq("address_type", "billing")
      .maybeSingle(),
  ]);
  if (!customer) notFound();

  const values = {
    tin: customer.tin,
    registration_no: customer.registration_no,
    sst_no: customer.sst_registration_no,
    phone: customer.phone,
    email: customer.email,
    address: address?.line1,
    city: address?.city,
    state: address?.state,
    postcode: address?.postcode,
  };

  return (
    <div className="space-y-6">
      <PageHeader
        title={`${customer.customer_code} · ${customer.name}`}
        description="Identiti dan alamat bil pelanggan untuk dokumen jualan dan MyInvois."
      />
      <Link className="text-sm underline" href="/app/customers">Kembali ke senarai pelanggan</Link>
      {hasPermission(session, "ar.customer.update") ? (
        <ActionForm action={updateCustomerProfileAction} submitLabel="Simpan profil pelanggan">
          <input type="hidden" name="customerId" value={customer.id} />
          <ProfileFields fields={CUSTOMER_PROFILE_FIELDS} values={values} />
          <p className="text-sm text-muted-foreground">Alamat bil disimpan apabila baris alamat diisi.</p>
        </ActionForm>
      ) : (
        <RecordTable
          columns={["Medan", "Nilai"]}
          rows={[
            ["TIN", values.tin ?? "—"],
            ["Nombor pendaftaran", values.registration_no ?? "—"],
            ["Nombor SST", values.sst_no ?? "—"],
            ["Telefon", values.phone ?? "—"],
            ["E-mel", values.email ?? "—"],
            ["Alamat", [values.address, values.postcode, values.city, values.state].filter(Boolean).join(", ") || "—"],
          ]}
        />
      )}
    </div>
  );
}
