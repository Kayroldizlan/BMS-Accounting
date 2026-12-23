"use client";

import { useActionState } from "react";

import { createBranchAction, type TenancyFormState } from "@/app/actions/tenancy";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";

export function BranchForm() {
  const [state, formAction, pending] = useActionState(createBranchAction, {
    error: null,
  } satisfies TenancyFormState);

  return (
    <form action={formAction} className="grid gap-3 sm:grid-cols-[8rem_1fr_auto] sm:items-end">
      <div className="space-y-2">
        <Label htmlFor="code">Code</Label>
        <Input id="code" name="code" required />
      </div>
      <div className="space-y-2">
        <Label htmlFor="name">Branch name</Label>
        <Input id="name" name="name" required />
      </div>
      <Button type="submit" disabled={pending}>
        {pending ? "Saving" : "Add branch"}
      </Button>
      {state.error ? (
        <p className="text-sm text-destructive sm:col-span-3" role="alert">
          {state.error}
        </p>
      ) : null}
    </form>
  );
}
