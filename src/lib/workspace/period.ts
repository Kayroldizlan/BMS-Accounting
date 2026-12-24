import { cookies } from "next/headers";

import { fiscalPeriodFor, fiscalYearLabel, periodsForFiscalYear } from "@/lib/accounting/fiscal";

export const PERIOD_COOKIE = "erp_period";

export type WorkspacePeriod = {
  today: string;
  yearLabel: string;
  startYear: number;
  month: string;
  from: string;
  to: string;
};

function todayIso(): string {
  return new Date().toISOString().slice(0, 10);
}

export async function getWorkspacePeriod(search?: {
  year?: string;
  month?: string;
}): Promise<WorkspacePeriod> {
  const store = await cookies();
  const cookie = store.get(PERIOD_COOKIE)?.value ?? "";
  const [cookieYear, cookieMonth] = cookie.split(":");
  const today = todayIso();
  const current = fiscalPeriodFor(today);
  const yearValue = search?.year || cookieYear || current.fiscalYearLabel.slice(0, 4);
  const startYear = Number(yearValue);
  const month = search?.month || cookieMonth || today.slice(0, 7);
  const periods = periodsForFiscalYear(Number.isFinite(startYear) ? startYear : Number(current.fiscalYearLabel.slice(0, 4)));
  const selected = periods.find((period) => period.startsOn.startsWith(month)) ?? fiscalPeriodFor(`${month}-01`);

  return {
    today,
    yearLabel: `${selected.fiscalYearLabel}`,
    startYear: Number(selected.fiscalYearLabel.slice(0, 4)),
    month: selected.startsOn.slice(0, 7),
    from: selected.startsOn,
    to: selected.endsOn,
  };
}

export function yearOptions(today = todayIso()): Array<{ startYear: number; label: string }> {
  const current = Number(fiscalYearLabel(today).slice(0, 4));
  return [current - 1, current, current + 1].map((startYear) => ({
    startYear,
    label: `${startYear}/${startYear + 1}`,
  }));
}

export function monthOptions(startYear: number) {
  return periodsForFiscalYear(startYear).map((period) => ({
    value: period.startsOn.slice(0, 7),
    label: period.startsOn.slice(0, 7),
    from: period.startsOn,
    to: period.endsOn,
  }));
}
