"use server";

import { revalidatePath } from "next/cache";
import { cookies } from "next/headers";
import { redirect } from "next/navigation";
import { z } from "zod";

import { COMPANY_COOKIE } from "@/lib/auth/session";
import { DEMO_COOKIE, isLocalDemoAuthEnabled } from "@/lib/demo/auth";
import { readPublicEnv } from "@/lib/env";
import { createClient } from "@/lib/supabase/server";

const credentialsSchema = z.object({
  email: z.string().email(),
  password: z.string().min(8),
  fullName: z.string().trim().max(120).optional(),
});

export type AuthFormState = { error: string | null };

export async function signInAction(
  _previous: AuthFormState,
  formData: FormData,
): Promise<AuthFormState> {
  if (!readPublicEnv().configured) {
    return { error: "Supabase is not configured." };
  }

  const parsed = credentialsSchema.safeParse({
    email: formData.get("email"),
    password: formData.get("password"),
  });
  if (!parsed.success) {
    return { error: "Enter a valid email and a password of at least 8 characters." };
  }

  const supabase = await createClient();
  const { error } = await supabase.auth.signInWithPassword({
    email: parsed.data.email,
    password: parsed.data.password,
  });
  if (error) {
    return { error: "Sign-in failed. Check the email and password." };
  }

  redirect("/app");
}

export async function signUpAction(
  _previous: AuthFormState,
  formData: FormData,
): Promise<AuthFormState> {
  if (!readPublicEnv().configured) {
    return { error: "Supabase is not configured." };
  }

  const parsed = credentialsSchema.safeParse({
    email: formData.get("email"),
    password: formData.get("password"),
    fullName: formData.get("fullName") ?? "",
  });
  if (!parsed.success) {
    return { error: "Enter your name, a valid email, and a password of at least 8 characters." };
  }

  const supabase = await createClient();
  const { error } = await supabase.auth.signUp({
    email: parsed.data.email,
    password: parsed.data.password,
    options: {
      data: { full_name: parsed.data.fullName ?? "" },
    },
  });
  if (error) {
    return { error: "The account could not be created." };
  }

  redirect("/app");
}

export async function signOutAction(): Promise<void> {
  if (readPublicEnv().configured) {
    const supabase = await createClient();
    await supabase.auth.signOut();
  }
  const cookieStore = await cookies();
  cookieStore.delete(COMPANY_COOKIE);
  cookieStore.delete(DEMO_COOKIE);
  redirect("/sign-in");
}

export async function startDemoAction(): Promise<void> {
  if (!isLocalDemoAuthEnabled()) {
    redirect("/sign-in");
  }
  const cookieStore = await cookies();
  cookieStore.set(DEMO_COOKIE, "1", {
    httpOnly: true,
    sameSite: "lax",
    secure: false,
    path: "/",
  });
  redirect("/app");
}

export async function selectCompanyAction(formData: FormData): Promise<void> {
  const companyId = String(formData.get("companyId") ?? "");
  if (!z.string().uuid().safeParse(companyId).success) {
    return;
  }
  const cookieStore = await cookies();
  cookieStore.set(COMPANY_COOKIE, companyId, {
    httpOnly: true,
    sameSite: "lax",
    secure: process.env.NODE_ENV === "production",
    path: "/",
  });
  revalidatePath("/app");
}
