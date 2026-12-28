import { revalidatePath } from "next/cache";

import type { ActionState } from "@/components/workspace/action-form";
import { friendlyAccountingError } from "@/lib/accounting/corrections";
import { parseMoney } from "@/lib/accounting/money";
import { rejectDemoWrite } from "@/lib/demo/request";
import { requireWorkspace } from "@/lib/workspace/access";

export async function runAction(
  path: string,
  work: (companyId: string) => Promise<void>,
): Promise<ActionState> {
  try {
    await rejectDemoWrite();
    const { company } = await requireWorkspace();
    await work(company.id);
    revalidatePath(path);
    revalidatePath("/app");
    return { error: null, success: "Disimpan." };
  } catch (error) {
    return { error: error instanceof Error ? friendlyAccountingError(error.message) : "Permintaan gagal." };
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

export function formValues(formData: FormData, key: string): string[] {
  return formData.getAll(key).map((value) => String(value).trim());
}

export function quantityPriceLines(formData: FormData) {
  const descriptions = formValues(formData, "description");
  const quantities = formValues(formData, "quantity");
  const unitPrices = formValues(formData, "unitPrice");
  const lines = descriptions
    .map((description, index) => ({
      description,
      quantity: quantities[index] ?? "",
      unitPrice: unitPrices[index] ?? "",
      discountAmount: "0",
    }))
    .filter((line) => line.description || line.quantity || line.unitPrice);
  if (lines.length === 0 || lines.some((line) => !line.description || !line.quantity || !line.unitPrice)) {
    throw new Error("Setiap baris memerlukan keterangan, kuantiti dan harga.");
  }
  return lines;
}

export function amountLines(formData: FormData) {
  const descriptions = formValues(formData, "description");
  const amounts = formValues(formData, "amount");
  const taxes = formValues(formData, "taxAmount");
  const lines = descriptions
    .map((description, index) => ({
      description,
      quantity: "1",
      amount: amounts[index] ?? "",
      taxAmount: taxes[index] || "0",
    }))
    .filter((line) => line.description || line.amount);
  if (lines.length === 0 || lines.some((line) => !line.description || !line.amount)) {
    throw new Error("Setiap baris memerlukan keterangan dan amaun.");
  }
  for (const line of lines) {
    if (line.taxAmount === "0") continue;
    let tax: bigint;
    let amount: bigint;
    try {
      tax = parseMoney(line.taxAmount);
      amount = parseMoney(line.amount);
    } catch {
      throw new Error("Amaun atau cukai tidak sah.");
    }
    if (tax < 0n || tax > amount) throw new Error("Cukai mesti antara sifar dan amaun baris.");
  }
  return lines;
}
