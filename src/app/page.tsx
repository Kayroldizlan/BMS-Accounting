import Link from "next/link";

import { Badge } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import {
  Card,
  CardContent,
  CardDescription,
  CardHeader,
  CardTitle,
} from "@/components/ui/card";
import { readPublicEnv } from "@/lib/env";

export const dynamic = "force-dynamic";

export default function HomePage() {
  const configured = readPublicEnv().configured;

  return (
    <div className="flex flex-1 flex-col">
      <header className="border-b">
        <div className="mx-auto flex w-full max-w-6xl items-center justify-between px-4 py-4">
          <div>
            <p className="text-xs font-medium tracking-[0.16em] text-muted-foreground uppercase">
              Phase 0
            </p>
            <p className="text-lg font-semibold">Malaysia Accounting ERP</p>
          </div>
          <div className="flex gap-2">
            <Button asChild variant="outline">
              <Link href={configured ? "/sign-in" : "/setup"}>
                {configured ? "Sign in" : "Configure"}
              </Link>
            </Button>
            {configured ? (
              <Button asChild>
                <Link href="/sign-up">Create account</Link>
              </Button>
            ) : null}
          </div>
        </div>
      </header>

      <main className="mx-auto flex w-full max-w-6xl flex-1 flex-col gap-8 px-4 py-10">
        <section className="max-w-3xl space-y-4">
          <Badge variant="secondary">MYR · 1 April to 31 March</Badge>
          <h1 className="text-4xl font-semibold tracking-tight text-balance">
            Standalone books for Malaysian companies.
          </h1>
          <p className="text-lg text-muted-foreground">
            This application is independent of BMS. Phase 0 establishes tenancy,
            authentication, permissions, the financial calendar, and the MyInvois
            boundary. Journal posting starts only after this phase is approved.
          </p>
        </section>

        <section className="grid gap-4 md:grid-cols-3">
          <Card>
            <CardHeader>
              <CardTitle>Company isolation</CardTitle>
              <CardDescription>
                Every company, branch, and membership is separated by PostgreSQL
                row-level security.
              </CardDescription>
            </CardHeader>
          </Card>
          <Card>
            <CardHeader>
              <CardTitle>Double-entry rules</CardTitle>
              <CardDescription>
                Debits and credits must balance before any later posting. Amounts
                are decimal values, never floating point.
              </CardDescription>
            </CardHeader>
          </Card>
          <Card>
            <CardHeader>
              <CardTitle>MyInvois boundary</CardTitle>
              <CardDescription>
                Sandbox and production stay separate. A document is valid only
                after LHDN confirms validation.
              </CardDescription>
            </CardHeader>
          </Card>
        </section>

        <section>
          <Card>
            <CardHeader>
              <CardTitle>Design system</CardTitle>
              <CardDescription>
                Shared controls used across desktop, tablet, and phone layouts.
              </CardDescription>
            </CardHeader>
            <CardContent className="flex flex-wrap gap-2">
              <Button>Primary</Button>
              <Button variant="secondary">Secondary</Button>
              <Button variant="outline">Outline</Button>
              <Badge>Open period</Badge>
              <Badge variant="secondary">Sandbox</Badge>
            </CardContent>
          </Card>
        </section>
      </main>
    </div>
  );
}
