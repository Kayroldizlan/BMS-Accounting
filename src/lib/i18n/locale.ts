import { cookies } from "next/headers";

import { LOCALES, type Locale } from "@/lib/i18n/messages";

export const LOCALE_COOKIE = "erp_locale";

export async function getLocale(): Promise<Locale> {
  const store = await cookies();
  const value = store.get(LOCALE_COOKIE)?.value;
  return LOCALES.includes(value as Locale) ? (value as Locale) : "ms";
}
