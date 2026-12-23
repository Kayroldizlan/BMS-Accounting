"use client";

import { useActionState } from "react";

import { createCompanyAction, type TenancyFormState } from "@/app/actions/tenancy";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";

export function CompanyForm() {
  const [state, formAction, pending] = useActionState(createCompanyAction, {
    error: null,
  } satisfies TenancyFormState);

  return (
    <form action={formAction} className="space-y-4">
      <div className="space-y-2">
        <Label htmlFor="legalName">Legal name</Label>
        <Input id="legalName" name="legalName" required />
      </div>
      <div className="grid gap-4 sm:grid-cols-2">
        <div className="space-y-2">
          <Label htmlFor="registrationNo">Registration number</Label>
          <Input id="registrationNo" name="registrationNo" />
        </div>
        <div className="space-y-2">
          <Label htmlFor="tin">Tax identification number</Label>
          <Input id="tin" name="tin" />
        </div>
      </div>
      <div className="space-y-2">
        <Label htmlFor="branchName">Head office branch</Label>
        <Input id="branchName" name="branchName" defaultValue="Head office" required />
      </div>
      {state.error ? (
        <p className="text-sm text-destructive" role="alert">
          {state.error}
        </p>
      ) : null}
      <Button type="submit" disabled={pending}>
        {pending ? "Creating" : "Create company"}
      </Button>
    </form>
  );
}
