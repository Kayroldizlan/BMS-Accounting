import { isDemoReadSession } from "@/lib/demo/request";

export async function InlineAction({
  action,
  id,
  label,
  allowed = true,
}: {
  action: (formData: FormData) => Promise<void>;
  id: string;
  label: string;
  allowed?: boolean;
}) {
  if (!allowed || (await isDemoReadSession())) return null;

  return (
    <form action={action}>
      <input type="hidden" name="id" value={id} />
      <button type="submit" className="text-sm underline">
        {label}
      </button>
    </form>
  );
}
