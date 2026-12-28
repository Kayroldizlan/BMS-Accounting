import Link from "next/link";

import { setPeriodAction } from "@/app/actions/workspace";
import { Button } from "@/components/ui/button";
import { EmptyState } from "@/components/workspace/empty-state";
import { t, type Locale } from "@/lib/i18n/messages";
import type { WorkspacePeriod } from "@/lib/workspace/period";

export function PeriodFilters({
  locale,
  period,
}: {
  locale: Locale;
  period: WorkspacePeriod;
}) {
  if (!period.hasFiscalYear) {
    return (
      <div className="space-y-3">
        <EmptyState title={t(locale, "emptyTitle")} body={t(locale, "onboardingYear")} />
        <Button asChild variant="outline">
          <Link href="/app/settings/fiscal-years">{t(locale, "setupYear")}</Link>
        </Button>
      </div>
    );
  }

  return (
    <form key={`${period.startYear}:${period.month}`} action={setPeriodAction} className="flex flex-wrap items-end gap-2">
      <label className="grid gap-1 text-xs">
        {t(locale, "financialYear")}
        <select
          name="year"
          defaultValue={String(period.startYear)}
          className="h-8 rounded-lg border bg-background px-2 text-sm"
        >
          {period.years.map((year) => (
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
          {period.months.map((month) => (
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
