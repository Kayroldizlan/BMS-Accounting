import { cookies } from "next/headers";

import { PERMISSIONS, type Permission } from "@/lib/auth/permissions";
import type { SessionContext } from "@/lib/auth/session";

export const DEMO_COOKIE = "erp_demo_session";
export const DEMO_USER_ID = "00000000-0000-4000-8000-0000000000d1";
export const DEMO_COMPANY_ID = "00000000-0000-4000-8000-0000000000c1";

export function isLocalDemoAuthEnabled(): boolean {
  return process.env.NODE_ENV === "development" && process.env.LOCAL_DEMO_AUTH === "true";
}

export function demoReadPermissions(): Permission[] {
  return PERMISSIONS.filter((permission) => permission.endsWith(".read"));
}

export function demoSessionContext(): SessionContext {
  return {
    userId: DEMO_USER_ID,
    email: "demo@local.invalid",
    demo: true,
    companies: [
      {
        id: DEMO_COMPANY_ID,
        legalName: "Demo Trading Sdn Bhd",
        role: "viewer",
      },
    ],
    activeCompany: {
      id: DEMO_COMPANY_ID,
      legalName: "Demo Trading Sdn Bhd",
      role: "viewer",
      permissions: demoReadPermissions(),
    },
  };
}

export async function hasDemoCookie(): Promise<boolean> {
  if (!isLocalDemoAuthEnabled()) return false;
  const store = await cookies();
  return store.get(DEMO_COOKIE)?.value === "1";
}
