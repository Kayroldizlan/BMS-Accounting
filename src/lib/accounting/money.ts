/**
 * MYR amounts are decimal strings, never IEEE floats.
 * Scale is 4 decimal places in storage. Display rounds half away from zero to 2.
 */

const SCALE = 4;
const FACTOR = 10n ** BigInt(SCALE);

export class MoneyError extends Error {
  constructor(message: string) {
    super(message);
    this.name = "MoneyError";
  }
}

export function parseMoney(input: string): bigint {
  const trimmed = input.trim();
  if (!/^-?\d+(\.\d{1,4})?$/.test(trimmed)) {
    throw new MoneyError(`Invalid MYR amount: ${input}`);
  }

  const negative = trimmed.startsWith("-");
  const unsigned = negative ? trimmed.slice(1) : trimmed;
  const [wholePart, fraction = ""] = unsigned.split(".");
  const whole = wholePart ?? "0";
  const padded = (fraction + "0000").slice(0, SCALE);
  const value = BigInt(whole) * FACTOR + BigInt(padded);
  return negative ? -value : value;
}

export function formatMoney(value: bigint): string {
  const negative = value < 0n;
  const absolute = negative ? -value : value;
  const whole = absolute / FACTOR;
  const fraction = (absolute % FACTOR).toString().padStart(SCALE, "0");
  return `${negative ? "-" : ""}${whole.toString()}.${fraction}`;
}

export function formatMyrDisplay(value: bigint): string {
  const negative = value < 0n;
  const absolute = negative ? -value : value;
  const cents = (absolute + 50n) / 100n;
  const whole = cents / 100n;
  const fraction = (cents % 100n).toString().padStart(2, "0");
  return `${negative ? "-" : ""}RM ${whole.toString()}.${fraction}`;
}

export type JournalLineAmount = {
  debit: string;
  credit: string;
};

export function assertBalancedJournal(lines: JournalLineAmount[]): void {
  if (lines.length < 2) {
    throw new MoneyError("A journal requires at least two lines");
  }

  let debit = 0n;
  let credit = 0n;

  for (const line of lines) {
    const debitAmount = parseMoney(line.debit);
    const creditAmount = parseMoney(line.credit);
    if (debitAmount < 0n || creditAmount < 0n) {
      throw new MoneyError("Debit and credit amounts cannot be negative");
    }
    if (debitAmount > 0n && creditAmount > 0n) {
      throw new MoneyError("A journal line cannot contain both a debit and a credit");
    }
    if (debitAmount === 0n && creditAmount === 0n) {
      throw new MoneyError("A journal line must contain a debit or a credit");
    }
    debit += debitAmount;
    credit += creditAmount;
  }

  if (debit !== credit) {
    throw new MoneyError(
      `Journal is unbalanced: debit ${formatMoney(debit)} credit ${formatMoney(credit)}`,
    );
  }
}
