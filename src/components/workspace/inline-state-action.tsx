"use client";

import { useActionState } from "react";

import type { ActionState } from "@/components/workspace/action-form";
import { useDemoMode } from "@/components/workspace/demo-mode";

export function InlineStateAction({
  action,
  id,
  label,
}: {
  action: (state: ActionState, formData: FormData) => Promise<ActionState>;
  id: string;
  label: string;
}) {
  const [state, formAction, pending] = useActionState(action, { error: null });
  const demo = useDemoMode();
  if (demo) return null;

  return (
    <form action={formAction} className="grid gap-1">
      <input type="hidden" name="id" value={id} />
      <button type="submit" disabled={pending} className="justify-self-start text-sm underline disabled:opacity-50">
        {pending ? "…" : label}
      </button>
      {state.error ? (
        <p role="alert" className="max-w-xs whitespace-normal text-xs text-destructive">
          {state.error}
        </p>
      ) : null}
    </form>
  );
}
