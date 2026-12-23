import Link from "next/link";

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

export default function SetupPage() {
  const env = readPublicEnv();

  return (
    <main className="mx-auto flex w-full max-w-2xl flex-1 flex-col justify-center px-4 py-12">
      <Card>
        <CardHeader>
          <CardTitle>
            <h1>Environment configuration</h1>
          </CardTitle>
          <CardDescription>
            Phase 0 does not create financial records. Connect a Supabase project
            before signing in.
          </CardDescription>
        </CardHeader>
        <CardContent className="space-y-4 text-sm">
          <p>
            Status:{" "}
            <strong>{env.configured ? "Supabase public keys are present" : "Supabase is not configured"}</strong>
          </p>
          <ul className="list-disc space-y-1 pl-5 text-muted-foreground">
            <li>NEXT_PUBLIC_SUPABASE_URL</li>
            <li>NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY</li>
            <li>SUPABASE_SECRET_KEY stays on the server</li>
            <li>MyInvois client secrets stay on the server and are separate for sandbox and production</li>
          </ul>
          <p className="text-muted-foreground">
            Apply migrations only after review. This screen does not run them.
          </p>
          <Button asChild variant="outline">
            <Link href="/">Back to overview</Link>
          </Button>
        </CardContent>
      </Card>
    </main>
  );
}
