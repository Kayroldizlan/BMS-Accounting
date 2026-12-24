import { redirect } from "next/navigation";

import { AppShell } from "@/components/layout/app-shell";
import { DemoModeProvider } from "@/components/workspace/demo-mode";
import { getSessionContext } from "@/lib/auth/session";
import { readPublicEnv } from "@/lib/env";
import { getLocale } from "@/lib/i18n/locale";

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

  const locale = await getLocale();

  return (
    <DemoModeProvider enabled={Boolean(session.demo)}>
      <AppShell
        email={session.email}
        companies={session.companies}
        activeCompanyId={session.activeCompany?.id ?? null}
        locale={locale}
        permissions={session.activeCompany?.permissions ?? []}
        demo={Boolean(session.demo)}
      >
        {children}
      </AppShell>
    </DemoModeProvider>
  );
}
