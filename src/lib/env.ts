import { z } from "zod";

const publicEnvSchema = z.object({
  NEXT_PUBLIC_SUPABASE_URL: z.string().url().optional().or(z.literal("")),
  NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY: z.string().optional().or(z.literal("")),
});

const serverEnvSchema = z.object({
  SUPABASE_SECRET_KEY: z.string().optional().or(z.literal("")),
  SUPABASE_SERVICE_ROLE_KEY: z.string().optional().or(z.literal("")),
  APP_ENCRYPTION_KEY: z.string().optional().or(z.literal("")),
  MYINVOIS_ENVIRONMENT: z.enum(["sandbox", "production"]).default("sandbox"),
  MYINVOIS_SANDBOX_CLIENT_ID: z.string().optional().or(z.literal("")),
  MYINVOIS_SANDBOX_CLIENT_SECRET: z.string().optional().or(z.literal("")),
  MYINVOIS_PRODUCTION_CLIENT_ID: z.string().optional().or(z.literal("")),
  MYINVOIS_PRODUCTION_CLIENT_SECRET: z.string().optional().or(z.literal("")),
  CRON_SECRET: z.string().optional().or(z.literal("")),
});

export type PublicEnv = {
  supabaseUrl: string | null;
  supabasePublishableKey: string | null;
  configured: boolean;
};

export function readPublicEnv(
  source: Record<string, string | undefined> = process.env,
): PublicEnv {
  const parsed = publicEnvSchema.parse({
    NEXT_PUBLIC_SUPABASE_URL: source.NEXT_PUBLIC_SUPABASE_URL ?? "",
    NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY:
      source.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY ?? "",
  });
  const supabaseUrl = parsed.NEXT_PUBLIC_SUPABASE_URL || null;
  const supabasePublishableKey = parsed.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY || null;
  return {
    supabaseUrl,
    supabasePublishableKey,
    configured: Boolean(supabaseUrl && supabasePublishableKey),
  };
}

export function readServerEnv(
  source: Record<string, string | undefined> = process.env,
) {
  return serverEnvSchema.parse({
    SUPABASE_SECRET_KEY: source.SUPABASE_SECRET_KEY ?? "",
    SUPABASE_SERVICE_ROLE_KEY: source.SUPABASE_SERVICE_ROLE_KEY ?? "",
    APP_ENCRYPTION_KEY: source.APP_ENCRYPTION_KEY ?? "",
    MYINVOIS_ENVIRONMENT: source.MYINVOIS_ENVIRONMENT || "sandbox",
    MYINVOIS_SANDBOX_CLIENT_ID: source.MYINVOIS_SANDBOX_CLIENT_ID ?? "",
    MYINVOIS_SANDBOX_CLIENT_SECRET: source.MYINVOIS_SANDBOX_CLIENT_SECRET ?? "",
    MYINVOIS_PRODUCTION_CLIENT_ID: source.MYINVOIS_PRODUCTION_CLIENT_ID ?? "",
    MYINVOIS_PRODUCTION_CLIENT_SECRET: source.MYINVOIS_PRODUCTION_CLIENT_SECRET ?? "",
    CRON_SECRET: source.CRON_SECRET ?? "",
  });
}

const FORBIDDEN_PUBLIC_NAMES = [
  "NEXT_PUBLIC_SUPABASE_SECRET_KEY",
  "NEXT_PUBLIC_SUPABASE_SERVICE_ROLE_KEY",
  "NEXT_PUBLIC_MYINVOIS_CLIENT_SECRET",
  "NEXT_PUBLIC_MYINVOIS_SANDBOX_CLIENT_SECRET",
  "NEXT_PUBLIC_MYINVOIS_PRODUCTION_CLIENT_SECRET",
  "NEXT_PUBLIC_APP_ENCRYPTION_KEY",
  "NEXT_PUBLIC_CRON_SECRET",
  "NEXT_PUBLIC_SUPABASE_DB_URL",
];

export function assertNoPublicSecrets(
  source: Record<string, string | undefined> = process.env,
): void {
  for (const name of FORBIDDEN_PUBLIC_NAMES) {
    if (source[name]) {
      throw new Error(`${name} must not be exposed to the browser`);
    }
  }
  const publishable = source.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY ?? "";
  if (publishable.startsWith("sb_secret_") || jwtRole(publishable) === "service_role") {
    throw new Error("NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY holds a secret key");
  }
}

function jwtRole(token: string): string | null {
  const payload = token.split(".")[1];
  if (!payload) return null;
  try {
    const decoded = JSON.parse(Buffer.from(payload, "base64url").toString("utf8")) as { role?: unknown };
    return typeof decoded.role === "string" ? decoded.role : null;
  } catch {
    return null;
  }
}
