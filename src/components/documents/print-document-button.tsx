"use client";

import { Button } from "@/components/ui/button";

export function PrintDocumentButton() {
  return (
    <Button type="button" variant="outline" onClick={() => window.print()}>
      Cetak / Simpan PDF
    </Button>
  );
}
