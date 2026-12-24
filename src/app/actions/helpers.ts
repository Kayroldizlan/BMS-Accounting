import { revalidatePath } from "next/cache";

import type { ActionState } from "@/components/workspace/action-form";
import { requireWorkspace } from "@/lib/workspace/access";

export async function runAction(
  path: string,
  work: (companyId: string) => Promise<void>,
): Promise<ActionState> {
  try {
    const { company } = await requireWorkspace();
    await work(company.id);
    revalidatePath(path);
    revalidatePath("/app");
    return { error: null, success: "Disimpan." };
  } catch (error) {
    return { error: error instanceof Error ? error.message : "Permintaan gagal." };
  }
}

export function required(formData: FormData, key: string): string {
  const value = String(formData.get(key) ?? "").trim();
  if (!value) throw new Error(`${key} diperlukan`);
  return value;
}

export function optional(formData: FormData, key: string): string | undefined {
  const value = String(formData.get(key) ?? "").trim();
  return value || undefined;
}
