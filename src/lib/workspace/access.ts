import { redirect } from "next/navigation";

import { getSessionContext, type SessionContext } from "@/lib/auth/session";
import { getLocale } from "@/lib/i18n/locale";
import { t } from "@/lib/i18n/messages";

export async function requireWorkspace() {
  const session = await getSessionContext();
  if (!session) redirect("/sign-in");
  if (!session.activeCompany) redirect("/app/onboarding");
  const locale = await getLocale();
  return { session, company: session.activeCompany, locale };
}

export function hasPermission(session: SessionContext, permission: string): boolean {
  if (session.demo && !permission.endsWith(".read")) return false;
  return Boolean(session.activeCompany?.permissions.includes(permission as never));
}

export async function permissionMessage() {
  const locale = await getLocale();
  return t(locale, "permissionDenied");
}
