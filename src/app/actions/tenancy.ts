"use server";

import { revalidatePath } from "next/cache";
import { cookies } from "next/headers";
import { redirect } from "next/navigation";
import { z } from "zod";

import { COMPANY_COOKIE, contextHasPermission, getSessionContext } from "@/lib/auth/session";
import { createClient } from "@/lib/supabase/server";
import { rejectDemoWrite } from "@/lib/demo/request";

const companySchema = z.object({
  legalName: z.string().trim().min(2).max(200),
  registrationNo: z.string().trim().max(40).optional(),
  tin: z.string().trim().max(20).optional(),
  branchName: z.string().trim().min(2).max(120),
});

export type TenancyFormState = { error: string | null };

export async function createCompanyAction(
  _previous: TenancyFormState,
  formData: FormData,
): Promise<TenancyFormState> {
  await rejectDemoWrite();
  const parsed = companySchema.safeParse({
    legalName: formData.get("legalName"),
    registrationNo: formData.get("registrationNo") ?? "",
    tin: formData.get("tin") ?? "",
    branchName: formData.get("branchName") || "Head office",
  });
  if (!parsed.success) {
    return { error: "Enter the legal name and head-office branch name." };
  }

  const supabase = await createClient();
  const { data, error } = await supabase.rpc("create_company", {
    p_legal_name: parsed.data.legalName,
    p_registration_no: parsed.data.registrationNo || null,
    p_tin: parsed.data.tin || null,
    p_branch_name: parsed.data.branchName,
  });

  if (error || typeof data !== "string") {
    return { error: "The company could not be created." };
  }

  const cookieStore = await cookies();
  cookieStore.set(COMPANY_COOKIE, data, {
    httpOnly: true,
    sameSite: "lax",
    secure: process.env.NODE_ENV === "production",
    path: "/",
  });
  redirect("/app");
}

export async function createBranchAction(
  _previous: TenancyFormState,
  formData: FormData,
): Promise<TenancyFormState> {
  await rejectDemoWrite();
  const context = await getSessionContext();
  if (!context?.activeCompany || !contextHasPermission(context, "branch.manage")) {
    return { error: "You do not have permission to manage branches." };
  }

  const parsed = z
    .object({
      code: z.string().trim().min(1).max(20),
      name: z.string().trim().min(2).max(120),
    })
    .safeParse({
      code: formData.get("code"),
      name: formData.get("name"),
    });
  if (!parsed.success) {
    return { error: "Enter a branch code and name." };
  }

  const supabase = await createClient();
  const { error } = await supabase.from("branches").insert({
    company_id: context.activeCompany.id,
    code: parsed.data.code.toUpperCase(),
    name: parsed.data.name,
    is_head_office: false,
  });
  if (error) {
    return { error: "The branch could not be saved." };
  }

  revalidatePath("/app/settings/branches");
  return { error: null };
}
