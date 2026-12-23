"use client";

import Link from "next/link";
import { usePathname } from "next/navigation";
import { useState } from "react";
import {
  Building2,
  Landmark,
  Menu,
  Shield,
  Users,
  Warehouse,
} from "lucide-react";

import { selectCompanyAction, signOutAction } from "@/app/actions/auth";
import { Button } from "@/components/ui/button";
import {
  Sheet,
  SheetContent,
  SheetHeader,
  SheetTitle,
  SheetTrigger,
} from "@/components/ui/sheet";
import { cn } from "@/lib/utils";

const NAV = [
  { href: "/app", label: "Overview", icon: Landmark },
  { href: "/app/settings/company", label: "Company", icon: Building2 },
  { href: "/app/settings/branches", label: "Branches", icon: Warehouse },
  { href: "/app/settings/members", label: "Members", icon: Users },
  { href: "/app/settings/roles", label: "Roles", icon: Shield },
  { href: "/app/settings/security", label: "Security", icon: Shield },
];

type ShellCompany = { id: string; legalName: string; role: string };

export function AppShell({
  children,
  email,
  companies,
  activeCompanyId,
}: {
  children: React.ReactNode;
  email: string | null;
  companies: ShellCompany[];
  activeCompanyId: string | null;
}) {
  const pathname = usePathname();
  const [open, setOpen] = useState(false);

  const nav = (
    <nav className="flex flex-col gap-1" aria-label="Primary">
      {NAV.map((item) => {
        const active = pathname === item.href;
        const Icon = item.icon;
        return (
          <Link
            key={item.href}
            href={item.href}
            onClick={() => setOpen(false)}
            className={cn(
              "flex items-center gap-2 rounded-lg px-3 py-2 text-sm",
              active
                ? "bg-sidebar-accent text-sidebar-accent-foreground"
                : "text-sidebar-foreground/80 hover:bg-sidebar-accent/70",
            )}
          >
            <Icon className="size-4" />
            {item.label}
          </Link>
        );
      })}
    </nav>
  );

  return (
    <div className="min-h-svh bg-background lg:grid lg:grid-cols-[16rem_1fr]">
      <aside className="hidden border-r border-sidebar-border bg-sidebar lg:flex lg:flex-col lg:gap-6 lg:p-4">
        <div>
          <p className="text-xs font-medium tracking-[0.16em] text-muted-foreground uppercase">
            Malaysia ERP
          </p>
          <p className="mt-1 text-lg font-semibold">Ledger</p>
        </div>
        {nav}
      </aside>

      <div className="flex min-h-svh flex-col">
        <header className="flex items-center gap-3 border-b px-4 py-3">
          <Sheet open={open} onOpenChange={setOpen}>
            <SheetTrigger asChild>
              <Button variant="outline" size="icon" className="lg:hidden" aria-label="Open menu">
                <Menu />
              </Button>
            </SheetTrigger>
            <SheetContent side="left" className="w-72 bg-sidebar">
              <SheetHeader>
                <SheetTitle>Malaysia ERP</SheetTitle>
              </SheetHeader>
              <div className="px-2">{nav}</div>
            </SheetContent>
          </Sheet>

          <div className="min-w-0 flex-1">
            <p className="truncate text-sm font-medium">
              {companies.find((company) => company.id === activeCompanyId)?.legalName ??
                "No company selected"}
            </p>
            <p className="truncate text-xs text-muted-foreground">{email}</p>
          </div>

          {companies.length > 1 ? (
            <form action={selectCompanyAction}>
              <select
                name="companyId"
                defaultValue={activeCompanyId ?? ""}
                className="h-8 max-w-40 rounded-lg border bg-background px-2 text-sm"
                onChange={(event) => event.currentTarget.form?.requestSubmit()}
                aria-label="Active company"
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
              Sign out
            </Button>
          </form>
        </header>

        <main className="flex-1 px-4 py-6 sm:px-6">{children}</main>

        <nav
          className="grid grid-cols-4 border-t bg-background px-2 py-2 lg:hidden"
          aria-label="Mobile"
        >
          {NAV.slice(0, 4).map((item) => (
            <Link
              key={item.href}
              href={item.href}
              className={cn(
                "rounded-md px-1 py-2 text-center text-xs",
                pathname === item.href ? "bg-muted font-medium" : "text-muted-foreground",
              )}
            >
              {item.label}
            </Link>
          ))}
        </nav>
      </div>
    </div>
  );
}
