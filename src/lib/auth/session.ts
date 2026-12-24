import { cookies } from "next/headers";

import { readPublicEnv } from "@/lib/env";
import { createClient } from "@/lib/supabase/server";
import type { Permission, Role } from "@/lib/auth/permissions";
import { demoSessionContext, hasDemoCookie } from "@/lib/demo/auth";

export const COMPANY_COOKIE = "erp_company_id";

export type SessionContext = {
  userId: string;
  email: string | null;
  companies: Array<{
    id: string;
    legalName: string;
    role: Role;
  }>;
  activeCompany: {
    id: string;
    legalName: string;
    role: Role;
    permissions: Permission[];
  } | null;
  demo?: boolean;
};

export async function getSessionContext(): Promise<SessionContext | null> {
  const env = readPublicEnv();
  if (!env.configured) return null;

  const supabase = await createClient();
  const { data } = await supabase.auth.getClaims();
  const userId = data?.claims?.sub;
  if (!userId || typeof userId !== "string") {
    return (await hasDemoCookie()) ? demoSessionContext() : null;
  }

  const emailClaim = data?.claims?.email;
  const email = typeof emailClaim === "string" ? emailClaim : null;

  const { data: memberships, error } = await supabase
    .from("memberships")
    .select("company_id, role_code, companies(id, legal_name)")
    .eq("user_id", userId)
    .eq("status", "active");

  if (error) {
    throw new Error("Unable to load company memberships");
  }

  const companies = (memberships ?? []).flatMap((row) => {
    const company = row.companies as { id: string; legal_name: string } | { id: string; legal_name: string }[] | null;
    const resolved = Array.isArray(company) ? company[0] : company;
    if (!resolved) return [];
    return [
      {
        id: resolved.id,
        legalName: resolved.legal_name,
        role: row.role_code as Role,
      },
    ];
  });

  const cookieStore = await cookies();
  const requested = cookieStore.get(COMPANY_COOKIE)?.value;
  const active = companies.find((company) => company.id === requested) ?? companies[0] ?? null;

  let permissions: Permission[] = [];
  if (active) {
    const { data: grants } = await supabase
      .from("role_permissions")
      .select("permission_code")
      .eq("role_code", active.role);
    permissions = (grants ?? []).map((grant) => grant.permission_code as Permission);
  }

  return {
    userId,
    email,
    companies,
    activeCompany: active
      ? { ...active, permissions }
      : null,
  };
}

export function contextHasPermission(
  context: SessionContext,
  permission: Permission,
): boolean {
  return Boolean(context.activeCompany?.permissions.includes(permission));
}
