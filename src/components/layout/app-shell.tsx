"use client";

import Link from "next/link";
import { usePathname } from "next/navigation";
import { useState } from "react";
import { Menu } from "lucide-react";

import { selectCompanyAction, signOutAction } from "@/app/actions/auth";
import { setLocaleAction } from "@/app/actions/workspace";
import { Button } from "@/components/ui/button";
import {
  Sheet,
  SheetContent,
  SheetHeader,
  SheetTitle,
  SheetTrigger,
} from "@/components/ui/sheet";
import { t, type Locale, type MessageKey } from "@/lib/i18n/messages";
import { NAV_GROUPS } from "@/lib/nav";
import { cn } from "@/lib/utils";

type ShellCompany = { id: string; legalName: string; role: string };

export function AppShell({
  children,
  email,
  companies,
  activeCompanyId,
  locale,
  permissions,
  demo = false,
}: {
  children: React.ReactNode;
  email: string | null;
  companies: ShellCompany[];
  activeCompanyId: string | null;
  locale: Locale;
  permissions: string[];
  demo?: boolean;
}) {
  const pathname = usePathname();
  const [open, setOpen] = useState(false);

  const groups = NAV_GROUPS.map((group) => ({
    ...group,
    items: group.items.filter((item) => demo || !item.permission || permissions.includes(item.permission)),
  })).filter((group) => group.items.length > 0);

  const nav = (
    <nav className="flex flex-col gap-4" aria-label="Primary">
      {groups.map((group) => (
        <div key={group.label} className="space-y-1">
          <p className="px-3 text-[11px] font-medium tracking-[0.14em] text-sidebar-foreground/60 uppercase">
            {t(locale, group.label as MessageKey)}
          </p>
          {group.items.map((item) => {
            const active = pathname === item.href || (item.href !== "/app" && pathname.startsWith(`${item.href}/`));
            return (
              <Link
                key={item.href}
                href={item.href}
                onClick={() => setOpen(false)}
                className={cn(
                  "block rounded-lg px-3 py-2 text-sm",
                  active
                    ? "bg-sidebar-accent text-sidebar-accent-foreground"
                    : "text-sidebar-foreground/80 hover:bg-sidebar-accent/70",
                )}
              >
                {t(locale, item.label)}
              </Link>
            );
          })}
        </div>
      ))}
    </nav>
  );

  return (
    <div className="min-h-svh bg-background lg:grid lg:grid-cols-[17rem_1fr]">
      <aside className="hidden overflow-y-auto border-r border-sidebar-border bg-sidebar lg:flex lg:flex-col lg:gap-6 lg:p-4">
        <div>
          <p className="text-xs font-medium tracking-[0.16em] text-muted-foreground uppercase">
            MYR · 1 Apr–31 Mac
          </p>
          <p className="mt-1 text-lg font-semibold text-sidebar-foreground">{t(locale, "appName")}</p>
        </div>
        {nav}
      </aside>

      <div className="flex min-h-svh flex-col">
        <header className="flex flex-wrap items-center gap-3 border-b px-4 py-3">
          <Sheet open={open} onOpenChange={setOpen}>
            <SheetTrigger asChild>
              <Button variant="outline" size="icon" className="lg:hidden" aria-label="Open menu">
                <Menu />
              </Button>
            </SheetTrigger>
            <SheetContent side="left" className="w-80 overflow-y-auto bg-sidebar">
              <SheetHeader>
                <SheetTitle>{t(locale, "appName")}</SheetTitle>
              </SheetHeader>
              <div className="px-2 pb-6">{nav}</div>
            </SheetContent>
          </Sheet>

          <div className="min-w-0 flex-1">
            <p className="truncate text-sm font-medium">
              {companies.find((company) => company.id === activeCompanyId)?.legalName ?? t(locale, "noCompany")}
            </p>
            <p className="truncate text-xs text-muted-foreground">{email}</p>
          </div>

          <form action={setLocaleAction}>
            <select
              name="locale"
              defaultValue={locale}
              className="h-8 rounded-lg border bg-background px-2 text-sm"
              aria-label={t(locale, "language")}
              onChange={(event) => event.currentTarget.form?.requestSubmit()}
            >
              <option value="ms">BM</option>
              <option value="en">EN</option>
            </select>
          </form>

          {companies.length > 1 ? (
            <form action={selectCompanyAction}>
              <select
                name="companyId"
                defaultValue={activeCompanyId ?? ""}
                className="h-8 max-w-40 rounded-lg border bg-background px-2 text-sm"
                aria-label="Active company"
                onChange={(event) => event.currentTarget.form?.requestSubmit()}
              >
                {companies.map((company) => (
                  <option key={company.id} value={company.id}>
                    {company.legalName}
                  </option>
                ))}
              </select>
            </form>
          ) : null}

          <form action={signOutAction}>
            <Button type="submit" variant="outline" size="sm">
              {t(locale, "signOut")}
            </Button>
          </form>
        </header>

        {demo ? (
          <p className="border-b bg-amber-50 px-4 py-2 text-sm text-amber-950">
            Demo session. Data on these screens is synthetic and read-only. It is not stored in Supabase.
          </p>
        ) : null}
        <main className="flex-1 px-4 py-6 sm:px-6">{children}</main>
      </div>
    </div>
  );
}
