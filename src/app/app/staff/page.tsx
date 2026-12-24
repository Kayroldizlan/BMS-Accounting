import { EmptyState } from "@/components/workspace/empty-state";
import { PageHeader } from "@/components/workspace/page-header";
import { RecordTable } from "@/components/workspace/record-table";
import { NAV_GROUPS } from "@/lib/nav";
import { t } from "@/lib/i18n/messages";
import { createReadClient } from "@/lib/supabase/read";
import { requireWorkspace } from "@/lib/workspace/access";

export default async function StaffPage() {
  const { company, locale } = await requireWorkspace();
  const supabase = await createReadClient();
  const { data: members } = await supabase
    .from("memberships")
    .select("id, role_code, status, profiles(full_name)")
    .eq("company_id", company.id);

  return (
    <div className="space-y-6">
      <PageHeader
        title={t(locale, "staff")}
        description="Andaian: kebenaran menu mengikut peranan sedia ada. Matriks Tiada / Lihat / Rekod / Padam tidak diperkenalkan sebagai ACL kedua."
      />
      {(members ?? []).length === 0 ? (
        <EmptyState title={t(locale, "emptyTitle")} body={t(locale, "emptyBody")} />
      ) : (
        <RecordTable
          columns={["Nama", "Peranan", "Status"]}
          rows={(members ?? []).map((member) => {
            const profile = member.profiles as { full_name?: string } | { full_name?: string }[] | null;
            const name = Array.isArray(profile) ? profile[0]?.full_name : profile?.full_name;
            return [name ?? "—", member.role_code, member.status];
          })}
        />
      )}
      <RecordTable
        columns={["Menu", "Kebenaran"]}
        rows={NAV_GROUPS.flatMap((group) =>
          group.items.map((item) => [t(locale, item.label), item.permission ?? "sesi sah"]),
        )}
      />
    </div>
  );
}
