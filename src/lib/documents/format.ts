import { parseMoney } from "@/lib/accounting/money";

export function presentText(value: string | null | undefined): string | null {
  const trimmed = value?.trim();
  return trimmed ? trimmed : null;
}

export function formatDocumentQuantity(value: string | number | null | undefined): string {
  if (value === null || value === undefined || value === "") return "—";
  const numeric = Number(value);
  if (!Number.isFinite(numeric)) return String(value);
  return String(numeric);
}

export function formatDocumentAmount(
  value: string | number | null | undefined,
  currency: string | null,
): string {
  if (value === null || value === undefined || value === "") {
    return currency ? `${currencyLabel(currency)} 0.00` : "0.00";
  }
  try {
    const parsed = parseMoney(String(value));
    const negative = parsed < 0n;
    const absolute = parsed < 0n ? -parsed : parsed;
    const cents = (absolute + 50n) / 100n;
    const whole = cents / 100n;
    const fraction = (cents % 100n).toString().padStart(2, "0");
    const amount = `${negative ? "-" : ""}${whole.toString()}.${fraction}`;
    return currency ? `${currencyLabel(currency)} ${amount}` : amount;
  } catch {
    return String(value);
  }
}

function currencyLabel(currency: string): string {
  return currency === "MYR" ? "RM" : currency;
}

export function formatAddress(parts: Array<string | null | undefined>): string | null {
  const lines = parts.map((part) => presentText(part)).filter((part): part is string => Boolean(part));
  return lines.length > 0 ? lines.join(", ") : null;
}
