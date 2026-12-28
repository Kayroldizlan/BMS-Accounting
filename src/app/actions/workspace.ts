"use server";

import { revalidatePath } from "next/cache";
import { cookies } from "next/headers";

import { LOCALE_COOKIE } from "@/lib/i18n/locale";
import { LOCALES, type Locale } from "@/lib/i18n/messages";
import { requireWorkspace } from "@/lib/workspace/access";
import { loadCompanyFiscalYears, PERIOD_COOKIE } from "@/lib/workspace/period";

export async function setLocaleAction(formData: FormData) {
  const locale = String(formData.get("locale") ?? "ms");
  if (!LOCALES.includes(locale as Locale)) return;
  const store = await cookies();
  store.set(LOCALE_COOKIE, locale, { path: "/", sameSite: "lax" });
  revalidatePath("/app", "layout");
}

export async function setPeriodAction(formData: FormData) {
  const year = String(formData.get("year") ?? "");
  const month = String(formData.get("month") ?? "");
  if (!/^\d{4}$/.test(year) || !/^\d{4}-\d{2}$/.test(month)) return;
  const { company } = await requireWorkspace();
  const years = await loadCompanyFiscalYears(company.id);
  if (!years.some((saved) => String(saved.startYear) === year)) return;
  const store = await cookies();
  store.set(PERIOD_COOKIE, `${year}:${month}`, { path: "/", sameSite: "lax" });
  revalidatePath("/app", "layout");
}
