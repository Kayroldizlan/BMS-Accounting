import Link from "next/link";

import { signInAction } from "@/app/actions/auth";
import { AuthForm } from "@/components/auth-form";
import {
  Card,
  CardContent,
  CardDescription,
  CardHeader,
  CardTitle,
} from "@/components/ui/card";
import { readPublicEnv } from "@/lib/env";

export const dynamic = "force-dynamic";

export default function SignInPage() {
  const configured = readPublicEnv().configured;

  return (
    <main className="mx-auto flex w-full max-w-md flex-1 flex-col justify-center px-4 py-12">
      <Card>
        <CardHeader>
          <CardTitle>
            <h1>Sign in</h1>
          </CardTitle>
          <CardDescription>
            Use the company account issued for this ERP. Sessions are verified on
            the server.
          </CardDescription>
        </CardHeader>
        <CardContent className="space-y-4">
          {configured ? (
            <AuthForm action={signInAction} mode="sign-in" />
          ) : (
            <p className="text-sm text-muted-foreground">
              Configure Supabase before signing in.{" "}
              <Link className="underline" href="/setup">
                Open setup
              </Link>
            </p>
          )}
          <p className="text-sm text-muted-foreground">
            No account yet?{" "}
            <Link className="underline" href="/sign-up">
              Create one
            </Link>
          </p>
        </CardContent>
      </Card>
    </main>
  );
}
