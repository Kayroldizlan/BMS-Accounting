"use client";

export default function AppError({
  error,
  reset,
}: {
  error: Error & { digest?: string };
  reset: () => void;
}) {
  return (
    <div className="space-y-3 rounded-xl border bg-card p-4">
      <p className="font-medium">Halaman tidak dapat dimuatkan.</p>
      <p className="text-sm text-muted-foreground">{error.message}</p>
      <button type="button" onClick={reset} className="rounded-lg border px-3 py-1.5 text-sm">
        Cuba lagi
      </button>
    </div>
  );
}
