import { redirect } from "next/navigation";

import { AppShell } from "@/components/layout/app-shell";
import { getSessionContext } from "@/lib/auth/session";
import { readPublicEnv } from "@/lib/env";

export const dynamic = "force-dynamic";

export default async function AuthenticatedLayout({
  children,
}: {
  children: React.ReactNode;
}) {
  if (!readPublicEnv().configured) {
    redirect("/setup");
  }

  const session = await getSessionContext();
  if (!session) {
    redirect("/sign-in");
  }

  return (
    <AppShell
      email={session.email}
      companies={session.companies}
      activeCompanyId={session.activeCompany?.id ?? null}
    >
      {children}
    </AppShell>
  );
}
