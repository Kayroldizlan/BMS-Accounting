import { redirect } from "next/navigation";

import {
  Card,
  CardContent,
  CardDescription,
  CardHeader,
  CardTitle,
} from "@/components/ui/card";
import { getSessionContext } from "@/lib/auth/session";
import { createReadClient } from "@/lib/supabase/read";

export default async function CompanySettingsPage() {
  const session = await getSessionContext();
  if (!session?.activeCompany) redirect("/app/onboarding");

  const supabase = await createReadClient();
  const { data: company } = await supabase
    .from("companies")
    .select("legal_name, registration_no, tin, base_currency, fiscal_year_start_month, timezone")
    .eq("id", session.activeCompany.id)
    .maybeSingle();

  return (
    <Card className="max-w-2xl">
      <CardHeader>
        <CardTitle>Company</CardTitle>
        <CardDescription>
          Currency and financial year are fixed for this product: MYR, 1 April to
          31 March.
        </CardDescription>
      </CardHeader>
      <CardContent className="grid gap-3 text-sm sm:grid-cols-2">
        <Field label="Legal name" value={company?.legal_name ?? "—"} />
        <Field label="Registration number" value={company?.registration_no ?? "—"} />
        <Field label="TIN" value={company?.tin ?? "—"} />
        <Field label="Currency" value={company?.base_currency ?? "MYR"} />
        <Field label="Financial year starts" value="1 April" />
        <Field label="Timezone" value={company?.timezone ?? "Asia/Kuala_Lumpur"} />
      </CardContent>
    </Card>
  );
}

function Field({ label, value }: { label: string; value: string }) {
  return (
    <div>
      <p className="text-muted-foreground">{label}</p>
      <p className="font-medium">{value}</p>
    </div>
  );
}
