"use client";

import { useActionState } from "react";

import { Button } from "@/components/ui/button";
import { useDemoMode } from "@/components/workspace/demo-mode";

export type ActionState = { error: string | null; success?: string | null };

export function ActionForm({
  action,
  children,
  submitLabel,
}: {
  action: (state: ActionState, formData: FormData) => Promise<ActionState>;
  children: React.ReactNode;
  submitLabel: string;
}) {
  const [state, formAction, pending] = useActionState(action, { error: null });
  const demo = useDemoMode();

  if (demo) {
    return <p className="text-sm text-muted-foreground">Demo mode is read-only. This action is disabled.</p>;
  }

  return (
    <form action={formAction} className="grid gap-3">
      {children}
      {state.error ? <p className="text-sm text-destructive">{state.error}</p> : null}
      {state.success ? <p className="text-sm text-muted-foreground">{state.success}</p> : null}
      <Button type="submit" disabled={pending}>
        {pending ? "…" : submitLabel}
      </Button>
    </form>
  );
}
