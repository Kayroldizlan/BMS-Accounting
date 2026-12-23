import Link from "next/link";
import { redirect } from "next/navigation";

import { Badge } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import {
  Card,
  CardDescription,
  CardHeader,
  CardTitle,
} from "@/components/ui/card";
import { getSessionContext } from "@/lib/auth/session";

export default async function AppHomePage() {
  const session = await getSessionContext();
  if (!session) redirect("/sign-in");
  if (!session.activeCompany) redirect("/app/onboarding");

  return (
    <div className="space-y-6">
      <div className="space-y-2">
        <Badge variant="secondary">Phase 0 foundation</Badge>
        <h1 className="text-2xl font-semibold">{session.activeCompany.legalName}</h1>
        <p className="text-muted-foreground">
          Signed in as {session.activeCompany.role}. Accounting modules are not
          open yet. This workspace currently covers company setup, branches,
          members, and permissions.
        </p>
      </div>
      <div className="grid gap-4 md:grid-cols-2">
        <Card>
          <CardHeader>
            <CardTitle>Financial calendar</CardTitle>
            <CardDescription>
              Books use Malaysian Ringgit. The financial year starts on 1 April
              and ends on 31 March.
            </CardDescription>
          </CardHeader>
        </Card>
        <Card>
          <CardHeader>
            <CardTitle>Next review gate</CardTitle>
            <CardDescription>
              Journal posting, period locks in the ledger, and MyInvois
              submission remain closed until Phase 0 is approved.
            </CardDescription>
          </CardHeader>
        </Card>
      </div>
      <Button asChild variant="outline">
        <Link href="/app/settings/company">Company settings</Link>
      </Button>
    </div>
  );
}
