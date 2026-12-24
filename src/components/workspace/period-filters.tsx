import { setPeriodAction } from "@/app/actions/workspace";
import { monthOptions, yearOptions, type WorkspacePeriod } from "@/lib/workspace/period";
import { t, type Locale } from "@/lib/i18n/messages";

export function PeriodFilters({
  locale,
  period,
}: {
  locale: Locale;
  period: WorkspacePeriod;
}) {
  return (
    <form action={setPeriodAction} className="flex flex-wrap items-end gap-2">
      <label className="grid gap-1 text-xs">
        {t(locale, "financialYear")}
        <select
          name="year"
          defaultValue={String(period.startYear)}
          className="h-8 rounded-lg border bg-background px-2 text-sm"
        >
          {yearOptions(period.today).map((year) => (
            <option key={year.startYear} value={year.startYear}>
              {year.label}
            </option>
          ))}
        </select>
      </label>
      <label className="grid gap-1 text-xs">
        {t(locale, "month")}
        <select
          name="month"
          defaultValue={period.month}
          className="h-8 rounded-lg border bg-background px-2 text-sm"
        >
          {monthOptions(period.startYear).map((month) => (
            <option key={month.value} value={month.value}>
              {month.label}
            </option>
          ))}
        </select>
      </label>
      <button type="submit" className="h-8 rounded-lg border px-3 text-sm">
        {t(locale, "search")}
      </button>
    </form>
  );
}
