import { formatMyrDisplay, parseMoney } from "@/lib/accounting/money";

export function displayMoney(value: string | number | null | undefined): string {
  if (value === null || value === undefined || value === "") return "RM 0.00";
  try {
    return formatMyrDisplay(parseMoney(String(value)));
  } catch {
    return String(value);
  }
}

export function todayIso(): string {
  return new Intl.DateTimeFormat("en-CA", { timeZone: "Asia/Kuala_Lumpur" }).format(new Date());
}

export function addDays(isoDate: string, days: number): string {
  const date = new Date(`${isoDate}T00:00:00Z`);
  date.setUTCDate(date.getUTCDate() + days);
  return date.toISOString().slice(0, 10);
}
