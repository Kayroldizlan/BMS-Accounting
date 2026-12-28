"use server";

import { revalidatePath } from "next/cache";

import { required, runAction } from "@/app/actions/helpers";
import type { ActionState } from "@/components/workspace/action-form";
import { updateMyInvoisCompanyProfile, updateMyInvoisCustomerProfile } from "@/lib/ar/service";
import { COMPANY_PROFILE_FIELDS, CUSTOMER_PROFILE_FIELDS, readProfile } from "@/lib/myinvois/readiness";
import { createReadClient } from "@/lib/supabase/read";
import { hasPermission, permissionMessage, requireWorkspace } from "@/lib/workspace/access";

export async function updateCompanyProfileAction(_state: ActionState, formData: FormData) {
  return runAction("/app/settings/myinvois", async (companyId) => {
    const { session } = await requireWorkspace();
    if (!hasPermission(session, "settings.manage")) throw new Error(await permissionMessage());
    await updateMyInvoisCompanyProfile(companyId, readProfile(formData, COMPANY_PROFILE_FIELDS));
    revalidatePath("/app", "layout");
  });
}

export async function updateCustomerProfileAction(_state: ActionState, formData: FormData) {
  return runAction("/app/customers", async (companyId) => {
    const { session } = await requireWorkspace();
    if (!hasPermission(session, "ar.customer.update")) throw new Error(await permissionMessage());
    const customerId = required(formData, "customerId");
    const supabase = await createReadClient();
    const { data: customer } = await supabase
      .from("customers")
      .select("id")
      .eq("company_id", companyId)
      .eq("id", customerId)
      .maybeSingle();
    if (!customer) throw new Error("Pelanggan tidak dijumpai.");
    await updateMyInvoisCustomerProfile(customerId, readProfile(formData, CUSTOMER_PROFILE_FIELDS));
    revalidatePath(`/app/customers/${customerId}`);
    revalidatePath("/app/settings/myinvois");
  });
}
