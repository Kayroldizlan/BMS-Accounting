import Link from "next/link";

import { signUpAction } from "@/app/actions/auth";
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

export default function SignUpPage() {
  const configured = readPublicEnv().configured;

  return (
    <main className="mx-auto flex w-full max-w-md flex-1 flex-col justify-center px-4 py-12">
      <Card>
        <CardHeader>
          <CardTitle>
            <h1>Create account</h1>
          </CardTitle>
          <CardDescription>
            The first company you create makes you its owner. No sample books are
            loaded.
          </CardDescription>
        </CardHeader>
        <CardContent className="space-y-4">
          {configured ? (
            <AuthForm action={signUpAction} mode="sign-up" />
          ) : (
            <p className="text-sm text-muted-foreground">
              Configure Supabase before creating an account.{" "}
              <Link className="underline" href="/setup">
                Open setup
              </Link>
            </p>
          )}
          <p className="text-sm text-muted-foreground">
            Already registered?{" "}
            <Link className="underline" href="/sign-in">
              Sign in
            </Link>
          </p>
        </CardContent>
      </Card>
    </main>
  );
}
