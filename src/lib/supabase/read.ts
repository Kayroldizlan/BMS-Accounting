import { isDemoReadSession } from "@/lib/demo/request";
import { createDemoClient } from "@/lib/demo/client";
import { createClient } from "@/lib/supabase/server";

export async function createReadClient() {
  if (await isDemoReadSession()) {
    return createDemoClient() as unknown as Awaited<ReturnType<typeof createClient>>;
  }
  return createClient();
}
