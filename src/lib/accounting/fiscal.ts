/** Malaysian financial year runs from 1 April to 31 March. Dates are YYYY-MM-DD. */

export const FISCAL_YEAR_START_MONTH = 4;
export const FISCAL_YEAR_START_DAY = 1;

export type FiscalPeriod = {
  fiscalYearLabel: string;
  periodNumber: number;
  startsOn: string;
  endsOn: string;
};

function parseIsoDate(isoDate: string): { year: number; month: number; day: number } {
  const match = /^(\d{4})-(\d{2})-(\d{2})$/.exec(isoDate);
  if (!match) {
    throw new Error(`Invalid date: ${isoDate}`);
  }
  const year = Number(match[1]);
  const month = Number(match[2]);
  const day = Number(match[3]);
  const probe = new Date(Date.UTC(year, month - 1, day));
  if (
    probe.getUTCFullYear() !== year ||
    probe.getUTCMonth() !== month - 1 ||
    probe.getUTCDate() !== day
  ) {
    throw new Error(`Invalid date: ${isoDate}`);
  }
  return { year, month, day };
}

function pad(value: number): string {
  return value.toString().padStart(2, "0");
}

function iso(year: number, month: number, day: number): string {
  return `${year}-${pad(month)}-${pad(day)}`;
}

function lastDayOfMonth(year: number, month: number): number {
  return new Date(Date.UTC(year, month, 0)).getUTCDate();
}

export function fiscalYearLabel(isoDate: string): string {
  const { year, month } = parseIsoDate(isoDate);
  const startYear = month >= FISCAL_YEAR_START_MONTH ? year : year - 1;
  return `${startYear}/${startYear + 1}`;
}

export function fiscalPeriodFor(isoDate: string): FiscalPeriod {
  const { year, month } = parseIsoDate(isoDate);
  const startYear = month >= FISCAL_YEAR_START_MONTH ? year : year - 1;
  const periodNumber = ((month - FISCAL_YEAR_START_MONTH + 12) % 12) + 1;
  const periodYear = month >= FISCAL_YEAR_START_MONTH ? year : year;
  return {
    fiscalYearLabel: `${startYear}/${startYear + 1}`,
    periodNumber,
    startsOn: iso(periodYear, month, 1),
    endsOn: iso(periodYear, month, lastDayOfMonth(periodYear, month)),
  };
}

export function periodsForFiscalYear(startYear: number): FiscalPeriod[] {
  const periods: FiscalPeriod[] = [];
  for (let index = 0; index < 12; index += 1) {
    const monthIndex = FISCAL_YEAR_START_MONTH - 1 + index;
    const year = startYear + Math.floor(monthIndex / 12);
    const month = (monthIndex % 12) + 1;
    periods.push(fiscalPeriodFor(iso(year, month, 1)));
  }
  return periods;
}
