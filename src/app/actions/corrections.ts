"use server";

import { revalidatePath } from "next/cache";

import type { ActionState } from "@/components/workspace/action-form";
import { CORRECTION_RULES, friendlyAccountingError, parseCorrectionInput } from "@/lib/accounting/corrections";
import { rejectDemoWrite } from "@/lib/demo/request";
import { correctDocument } from "@/lib/ops/service";
import { hasPermission, permissionMessage, requireWorkspace } from "@/lib/workspace/access";

export async function correctDocumentAction(_state: ActionState, formData: FormData): Promise<ActionState> {
  try {
    await rejectDemoWrite();
    const { session } = await requireWorkspace();
    const input = parseCorrectionInput({
      target: String(formData.get("correctionTarget") ?? ""),
      date: String(formData.get("correctionDate") ?? ""),
      reason: String(formData.get("correctionReason") ?? ""),
    });
    if (!hasPermission(session, input.permission)) return { error: await permissionMessage() };
    await correctDocument(input);
    revalidatePath(CORRECTION_RULES[input.type].path);
    revalidatePath("/app", "layout");
    return {
      error: null,
      success: input.action === "cancel" ? "Rekod draf telah dibatalkan." : "Rekod telah disongsangkan.",
    };
  } catch (error) {
    return { error: error instanceof Error ? friendlyAccountingError(error.message) : "Pembetulan gagal." };
  }
}
