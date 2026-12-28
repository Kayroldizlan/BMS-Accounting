import { cookies } from "next/headers";

import { periodsForFiscalYear } from "@/lib/accounting/fiscal";
import { createReadClient } from "@/lib/supabase/read";

export const PERIOD_COOKIE = "erp_period";

export type SavedFiscalYear = {
  id: string;
  label: string;
  startsOn: string;
  endsOn: string;
  status: string;
  startYear: number;
};

export type PeriodMonthOption = {
  value: string;
  label: string;
  from: string;
  to: string;
};

export type WorkspacePeriod = {
  today: string;
  yearLabel: string;
  startYear: number;
  month: string;
  from: string;
  to: string;
  years: Array<{ startYear: number; label: string }>;
  months: PeriodMonthOption[];
  hasFiscalYear: boolean;
};

type SavedFiscalPeriod = {
  fiscalYearId: string;
  startsOn: string;
  endsOn: string;
};

function todayIso(): string {
  return new Date().toISOString().slice(0, 10);
}

function startYearFromDate(isoDate: string): number {
  return Number(isoDate.slice(0, 4));
}

export async function loadCompanyFiscalYears(companyId: string): Promise<SavedFiscalYear[]> {
  const supabase = await createReadClient();
  const { data, error } = await supabase
    .from("fiscal_years")
    .select("id, label, starts_on, ends_on, status")
    .eq("company_id", companyId)
    .order("starts_on", { ascending: true });
  if (error) return [];
  return (data ?? []).map((row) => ({
    id: row.id,
    label: row.label,
    startsOn: row.starts_on,
    endsOn: row.ends_on,
    status: row.status,
    startYear: startYearFromDate(row.starts_on),
  }));
}

async function loadCompanyFiscalPeriods(companyId: string): Promise<SavedFiscalPeriod[]> {
  const supabase = await createReadClient();
  const { data, error } = await supabase
    .from("fiscal_periods")
    .select("fiscal_year_id, starts_on, ends_on")
    .eq("company_id", companyId)
    .order("starts_on", { ascending: true });
  if (error) return [];
  return (data ?? []).map((row) => ({
    fiscalYearId: row.fiscal_year_id,
    startsOn: row.starts_on,
    endsOn: row.ends_on,
  }));
}

function pickDefaultYear(years: SavedFiscalYear[], today: string): SavedFiscalYear {
  const openContainingToday = years.find(
    (year) => year.status === "open" && year.startsOn <= today && today <= year.endsOn,
  );
  if (openContainingToday) return openContainingToday;
  const openYears = years.filter((year) => year.status === "open");
  const latestOpen = openYears[openYears.length - 1];
  if (latestOpen) return latestOpen;
  const latest = years[years.length - 1];
  if (!latest) {
    throw new Error("No saved financial year");
  }
  return latest;
}

function monthsForYear(year: SavedFiscalYear, periods: SavedFiscalPeriod[]): PeriodMonthOption[] {
  const saved = periods
    .filter((period) => period.fiscalYearId === year.id)
    .map((period) => ({
      value: period.startsOn.slice(0, 7),
      label: period.startsOn.slice(0, 7),
      from: period.startsOn,
      to: period.endsOn,
    }));
  if (saved.length > 0) return saved;
  return periodsForFiscalYear(year.startYear).map((period) => ({
    value: period.startsOn.slice(0, 7),
    label: period.startsOn.slice(0, 7),
    from: period.startsOn,
    to: period.endsOn,
  }));
}

function emptyPeriod(today: string): WorkspacePeriod {
  return {
    today,
    yearLabel: "",
    startYear: 0,
    month: "",
    from: today,
    to: today,
    years: [],
    months: [],
    hasFiscalYear: false,
  };
}

export async function getWorkspacePeriod(
  companyId: string,
  search?: {
    year?: string;
    month?: string;
  },
): Promise<WorkspacePeriod> {
  const store = await cookies();
  const cookie = store.get(PERIOD_COOKIE)?.value ?? "";
  const [cookieYear, cookieMonth] = cookie.split(":");
  const today = todayIso();
  const years = await loadCompanyFiscalYears(companyId);
  if (years.length === 0) return emptyPeriod(today);

  const requestedYear = search?.year || cookieYear;
  const selectedYear =
    years.find((year) => String(year.startYear) === requestedYear) ?? pickDefaultYear(years, today);
  const months = monthsForYear(selectedYear, await loadCompanyFiscalPeriods(companyId));
  const requestedMonth = search?.month || cookieMonth;
  const selectedMonth =
    months.find((month) => month.value === requestedMonth) ??
    months.find((month) => month.value === today.slice(0, 7)) ??
    months[months.length - 1];
  if (!selectedMonth) return emptyPeriod(today);

  return {
    today,
    yearLabel: selectedYear.label,
    startYear: selectedYear.startYear,
    month: selectedMonth.value,
    from: selectedMonth.from,
    to: selectedMonth.to,
    years: years.map((year) => ({ startYear: year.startYear, label: year.label })),
    months,
    hasFiscalYear: true,
  };
}
