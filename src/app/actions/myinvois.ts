"use server";

import { revalidatePath } from "next/cache";

import { optional, required, runAction } from "@/app/actions/helpers";
import type { ActionState } from "@/components/workspace/action-form";
import { myinvoisActionSchema, myinvoisRejectSchema, myinvoisSubmitSchema } from "@/lib/ar/schemas";
import { updateMyInvoisCompanyProfile, updateMyInvoisCustomerProfile } from "@/lib/ar/service";
import { myInvoisRuntime, processMyInvoisQueue, saveMyInvoisCredentials } from "@/lib/myinvois/runtime";
import { actOnMyInvois, rejectMyInvois, setMyInvoisTaxType, submitToMyInvois } from "@/lib/myinvois/service";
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

const PATH = "/app/settings/myinvois";

async function permit(permission: string) {
  const { session } = await requireWorkspace();
  if (!hasPermission(session, permission)) throw new Error(await permissionMessage());
  return session;
}

export async function submitMyInvoisAction(_state: ActionState, formData: FormData) {
  return runAction(PATH, async (companyId) => {
    await permit("ar.myinvois.submit");
    const [sourceType, sourceId] = required(formData, "myinvoisSource").split(":");
    const parsed = myinvoisSubmitSchema.safeParse({ companyId, sourceType, sourceId, environment: myInvoisRuntime().environment });
    if (!parsed.success) throw new Error("Dokumen MyInvois tidak sah.");
    await submitToMyInvois(companyId, parsed.data.sourceType, parsed.data.sourceId, parsed.data.environment);
  });
}

async function act(submissionId: string, action: string, reason?: string) {
  await permit(action === "cancel" ? "einvoice.cancel" : "ar.myinvois.submit");
  const parsed = myinvoisActionSchema.safeParse({ submissionId, action, reason });
  if (!parsed.success) throw new Error("Tindakan MyInvois tidak sah.");
  await actOnMyInvois(parsed.data.submissionId, parsed.data.action, parsed.data.reason);
}

export async function refreshMyInvoisAction(_state: ActionState, formData: FormData) {
  return runAction(PATH, () => act(required(formData, "id"), "refresh"));
}

export async function retryMyInvoisAction(_state: ActionState, formData: FormData) {
  return runAction(PATH, () => act(required(formData, "id"), "retry"));
}

export async function cancelMyInvoisAction(_state: ActionState, formData: FormData) {
  return runAction(PATH, () => act(required(formData, "cancelSubmission"), "cancel", required(formData, "cancelReason")));
}

export async function rejectMyInvoisAction(_state: ActionState, formData: FormData) {
  return runAction(PATH, async (companyId) => {
    await permit("einvoice.cancel");
    const parsed = myinvoisRejectSchema.safeParse({
      companyId,
      environment: myInvoisRuntime().environment,
      uuid: required(formData, "rejectUuid"),
      reason: required(formData, "rejectReason"),
    });
    if (!parsed.success) throw new Error("UUID atau sebab penolakan tidak sah.");
    await rejectMyInvois(companyId, parsed.data.environment, parsed.data.uuid, parsed.data.reason);
  });
}

export async function processMyInvoisAction() {
  return runAction(PATH, async (companyId) => {
    await permit("ar.myinvois.submit");
    const result = await processMyInvoisQueue({ companyId, limit: 5, budgetMs: 25_000 });
    if (!result.enabled) throw new Error("Penghantaran langsung MyInvois dimatikan pada pelayan ini.");
  });
}

export async function saveMyInvoisCredentialsAction(_state: ActionState, formData: FormData) {
  return runAction(PATH, async (companyId) => {
    const session = await permit("settings.manage");
    const runtime = myInvoisRuntime();
    if (!runtime.serverReady) throw new Error("APP_ENCRYPTION_KEY dan kunci pelayan Supabase diperlukan.");
    const read = (key: string, max: number) => {
      const value = required(formData, key);
      if (value.length > max) throw new Error(`${key} terlalu panjang.`);
      return value;
    };
    try {
      await saveMyInvoisCredentials({
        companyId,
        environment: runtime.environment,
        actor: session.userId,
        clientId: read("clientId", 200),
        clientSecret: read("clientSecret", 500),
        certificate: read("certificate", 20_000),
        privateKey: read("privateKey", 20_000),
      });
    } catch (error) {
      // Only known, secret-free messages reach the browser.
      const message = error instanceof Error ? error.message : "";
      if (/^(MyInvois|permission denied|clientId|clientSecret|certificate|privateKey)/.test(message)) throw error;
      throw new Error("Kelayakan MyInvois tidak dapat disimpan.");
    }
  });
}

export async function setMyInvoisTaxTypeAction(_state: ActionState, formData: FormData) {
  return runAction(PATH, async () => {
    await permit("settings.manage");
    await setMyInvoisTaxType(required(formData, "taxCodeId"), optional(formData, "taxType") ?? null);
  });
}
