import { NextResponse } from "next/server";

import { requireApiUser } from "@/lib/accounting/http";
import { apFailure, apOutcomeStatus } from "@/lib/ap/http";

export async function apCreated(action: () => Promise<unknown>) {
  const auth = await requireApiUser();
  if (auth.error) return auth.error;
  try {
    const id = await action();
    return NextResponse.json({ outcome: "created", id }, { status: 201 });
  } catch (error) {
    return apFailure(error);
  }
}

export async function apUpdated(id: string, action: () => Promise<unknown>) {
  const auth = await requireApiUser();
  if (auth.error) return auth.error;
  try {
    await action();
    return NextResponse.json({ outcome: "updated", id }, { status: 200 });
  } catch (error) {
    return apFailure(error);
  }
}

export async function apResult(action: () => Promise<unknown>) {
  const auth = await requireApiUser();
  if (auth.error) return auth.error;
  try {
    const result = await action() as { outcome?: string };
    return NextResponse.json(result, { status: apOutcomeStatus(result?.outcome) });
  } catch (error) {
    return apFailure(error);
  }
}
