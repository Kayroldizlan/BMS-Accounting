import { redirect } from "next/navigation";

import { CompanyForm } from "@/components/company-form";
import {
  Card,
  CardContent,
  CardDescription,
  CardHeader,
  CardTitle,
} from "@/components/ui/card";
import { getSessionContext } from "@/lib/auth/session";

export default async function OnboardingPage() {
  const session = await getSessionContext();
  if (!session) redirect("/sign-in");
  if (session.activeCompany) redirect("/app");

  return (
    <Card className="max-w-xl">
      <CardHeader>
        <CardTitle>Create the first company</CardTitle>
        <CardDescription>
          This creates the company, its head office, and your owner membership.
          It does not create opening balances or sample transactions.
        </CardDescription>
      </CardHeader>
      <CardContent>
        <CompanyForm />
      </CardContent>
    </Card>
  );
}
