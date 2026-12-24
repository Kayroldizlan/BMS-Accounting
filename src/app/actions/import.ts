"use server";

import { createCustomer } from "@/lib/ar/service";
import { createSupplier } from "@/lib/ap/service";
import { createProduct } from "@/lib/ops/service";
import { required, runAction } from "@/app/actions/helpers";
import type { ActionState } from "@/components/workspace/action-form";
import { rejectDemoWrite } from "@/lib/demo/request";

type PreviewRow = { code: string; name: string; extra?: string };

function parseCsv(text: string): PreviewRow[] {
  return text
    .split(/\r?\n/)
    .map((line) => line.trim())
    .filter(Boolean)
    .slice(1)
    .map((line) => {
      const [code, name, extra] = line.split(",").map((part) => part.trim());
      return { code: code ?? "", name: name ?? "", extra };
    })
    .filter((row) => row.code && row.name);
}

export async function previewImportAction(_state: ActionState, formData: FormData): Promise<ActionState> {
  await rejectDemoWrite();
  const kind = required(formData, "kind");
  const csv = required(formData, "csv");
  const rows = parseCsv(csv);
  if (rows.length === 0) return { error: "Tiada baris sah. Gunakan pengepala code,name." };
  return { error: null, success: `${kind}: ${rows.length} baris sedia diimport.` };
}

export async function confirmImportAction(_state: ActionState, formData: FormData) {
  await rejectDemoWrite();
  return runAction("/app/import", async (companyId) => {
    const kind = required(formData, "kind");
    const rows = parseCsv(required(formData, "csv"));
    for (const row of rows) {
      if (kind === "customers") {
        await createCustomer({
          companyId,
          code: row.code,
          name: row.name,
          customerType: "business",
          residency: "local",
          currency: "MYR",
        });
      } else if (kind === "suppliers") {
        await createSupplier({
          companyId,
          code: row.code,
          registeredName: row.name,
          currency: "MYR",
          paymentTermDays: 0,
        });
      } else if (kind === "products") {
        await createProduct({
          companyId,
          sku: row.code,
          name: row.name,
          productType: "goods",
          salePrice: row.extra || "0",
          costPrice: "0",
          trackStock: true,
        });
      } else {
        throw new Error("Jenis import tidak disokong");
      }
    }
  });
}
