// Validates deployment environment variables without printing their values.
const env = process.env;
const problems = [];
const has = (name) => Boolean(env[name]?.trim());

for (const name of ["NEXT_PUBLIC_SUPABASE_URL", "NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY"]) {
  if (!has(name)) problems.push(`${name} is missing`);
}
if (has("NEXT_PUBLIC_SUPABASE_URL") && !env.NEXT_PUBLIC_SUPABASE_URL.startsWith("https://")) {
  problems.push("NEXT_PUBLIC_SUPABASE_URL must use https");
}
if (env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY?.startsWith("sb_secret_")) problems.push("NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY holds a secret key");
for (const name of Object.keys(env)) {
  if (name.startsWith("NEXT_PUBLIC_") && /SECRET|SERVICE_ROLE|PRIVATE|ENCRYPTION|DB_URL/.test(name) && has(name)) {
    problems.push(`${name} must not be exposed to the browser`);
  }
}
if (has("LOCAL_DEMO_AUTH")) problems.push("LOCAL_DEMO_AUTH must be unset");
if (has("SUPABASE_DB_URL")) problems.push("SUPABASE_DB_URL should not be given to the application host");

const environment = env.MYINVOIS_ENVIRONMENT || "sandbox";
if (!["sandbox", "production"].includes(environment)) problems.push("MYINVOIS_ENVIRONMENT must be sandbox or production");
for (const name of ["MYINVOIS_LIVE_SUBMIT", "MYINVOIS_ALLOW_PRODUCTION"]) {
  if (has(name) && !["true", "false"].includes(env[name])) problems.push(`${name} must be true or false`);
}
if (has("APP_ENCRYPTION_KEY") && Buffer.from(env.APP_ENCRYPTION_KEY, "base64").length !== 32) {
  problems.push("APP_ENCRYPTION_KEY must be 32 bytes encoded as base64");
}
if (has("CRON_SECRET") && env.CRON_SECRET.length < 16) problems.push("CRON_SECRET must be at least 16 characters");
if (env.MYINVOIS_LIVE_SUBMIT === "true") {
  if (!has("APP_ENCRYPTION_KEY")) problems.push("APP_ENCRYPTION_KEY is required for MyInvois");
  if (!has("SUPABASE_SECRET_KEY") && !has("SUPABASE_SERVICE_ROLE_KEY")) problems.push("SUPABASE_SECRET_KEY is required for MyInvois");
  if (!has("CRON_SECRET")) problems.push("CRON_SECRET is required for the scheduled MyInvois worker");
  if (environment === "production" && env.MYINVOIS_ALLOW_PRODUCTION !== "true") {
    problems.push("Production MyInvois stays off until MYINVOIS_ALLOW_PRODUCTION=true");
  }
}

if (problems.length > 0) {
  for (const problem of problems) console.error(`- ${problem}`);
  process.exit(1);
}
console.log("Deployment environment looks complete.");
