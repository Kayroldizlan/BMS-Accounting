// Runs the browser role tests against a disposable local Supabase stack.
// Never reads or uses hosted Supabase credentials.
import { spawn, spawnSync } from "node:child_process";
import { randomBytes } from "node:crypto";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const workdir = path.join(os.tmpdir(), "erp-e2e-stack");
const appPort = Number(process.env.E2E_APP_PORT ?? 3100);
const apiPort = Number(process.env.E2E_API_PORT ?? 55321);
const keep = process.env.E2E_KEEP === "1";
const appUrl = `http://127.0.0.1:${appPort}`;

function run(command, args, options = {}) {
  const result = spawnSync(command, args, { encoding: "utf8", maxBuffer: 64 * 1024 * 1024, ...options });
  if (result.status !== 0) {
    const tail = `${result.stdout ?? ""}\n${result.stderr ?? ""}`.split("\n").slice(-30).join("\n");
    throw new Error(`${command} ${args[0]} failed${options.quiet ? "" : `:\n${tail}`}`);
  }
  return result.stdout;
}

const config = `project_id = "erp-e2e"
[api]
port = ${apiPort}
schemas = ["public", "graphql_public"]
extra_search_path = ["public", "extensions"]
max_rows = 1000
[db]
port = ${apiPort + 1}
shadow_port = ${apiPort - 1}
major_version = 17
[db.seed]
enabled = false
[studio]
enabled = false
[local_smtp]
enabled = false
[realtime]
enabled = false
[analytics]
enabled = false
[edge_runtime]
enabled = false
[auth]
enabled = true
site_url = "${appUrl}"
[auth.email]
enable_confirmations = false
[auth.rate_limit]
sign_in_sign_ups = 1000
token_refresh = 1000
`;

const exclude = "realtime,imgproxy,mailpit,postgres-meta,studio,edge-runtime,logflare,vector,supavisor";
let server;

function stopStack() {
  spawnSync("supabase", ["stop", "--workdir", workdir, "--no-backup"], { encoding: "utf8" });
  fs.rmSync(workdir, { recursive: true, force: true });
}

async function main() {
  if (!fs.existsSync(path.join(workdir, "supabase", "config.toml"))) {
    fs.mkdirSync(path.join(workdir, "supabase", "migrations"), { recursive: true });
    fs.writeFileSync(path.join(workdir, "supabase", "config.toml"), config);
    for (const file of fs.readdirSync(path.join(root, "supabase", "migrations"))) {
      if (file.endsWith(".sql")) fs.copyFileSync(path.join(root, "supabase", "migrations", file), path.join(workdir, "supabase", "migrations", file));
    }
    console.log("Starting disposable Supabase stack…");
    run("supabase", ["start", "--workdir", workdir, "-x", exclude], { quiet: true });
  }
  const status = JSON.parse(run("supabase", ["status", "--workdir", workdir, "-o", "json"], { quiet: true }));
  const api = new URL(status.API_URL);
  if (api.hostname !== "127.0.0.1" || Number(api.port) !== apiPort) throw new Error("Refusing to run against a non-local Supabase URL");

  // Blank every variable from local env files so none can leak into this run.
  const env = { ...process.env };
  for (const file of fs.readdirSync(root)) {
    if (!file.startsWith(".env")) continue;
    for (const line of fs.readFileSync(path.join(root, file), "utf8").split("\n")) {
      const key = line.match(/^\s*(?:export\s+)?([A-Za-z_][A-Za-z0-9_]*)\s*=/)?.[1];
      if (key) env[key] = "";
    }
  }
  for (const key of Object.keys(env)) {
    if (/^(NEXT_PUBLIC_|SUPABASE_|MYINVOIS_|APP_ENCRYPTION_KEY|CRON_SECRET|LOCAL_DEMO_AUTH)/.test(key)) env[key] = "";
  }
  const publishable = status.PUBLISHABLE_KEY || status.ANON_KEY;
  const secret = status.SECRET_KEY || status.SERVICE_ROLE_KEY;
  Object.assign(env, {
    NEXT_PUBLIC_SUPABASE_URL: status.API_URL,
    NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY: publishable,
    SUPABASE_SECRET_KEY: secret,
    APP_ENCRYPTION_KEY: randomBytes(32).toString("base64"),
    MYINVOIS_ENVIRONMENT: "sandbox",
    // Live mode is on so the MyInvois controls render. The disposable company only holds
    // placeholder ciphertext, so the worker stops before any network request.
    MYINVOIS_LIVE_SUBMIT: "true",
    MYINVOIS_ALLOW_PRODUCTION: "false",
    CRON_SECRET: randomBytes(24).toString("hex"),
    NEXT_TELEMETRY_DISABLED: "1",
  });

  const next = path.join(root, "node_modules", "next", "dist", "bin", "next");
  if (process.env.E2E_SKIP_BUILD !== "1") {
    console.log("Building the app for the disposable stack…");
    run(process.execPath, [next, "build"], { cwd: root, env });
  }
  const log = fs.openSync(path.join(os.tmpdir(), "erp-e2e-app.log"), "w");
  server = spawn(process.execPath, [next, "start", "-H", "127.0.0.1", "-p", String(appPort)], { cwd: root, env, stdio: ["ignore", log, log] });
  for (let i = 0; ; i += 1) {
    try {
      if ((await fetch(`${appUrl}/sign-in`)).ok) break;
    } catch {}
    if (i > 60 || server.exitCode !== null) throw new Error("The e2e app did not start");
    await new Promise((resolve) => setTimeout(resolve, 500));
  }

  const { runRoleTests } = await import("../tests/e2e/roles.mjs");
  await runRoleTests({ root, appUrl, apiUrl: status.API_URL, publishable, secret, cronSecret: env.CRON_SECRET });
}

let code = 0;
try {
  await main();
} catch (error) {
  console.error(error instanceof Error ? error.message : error);
  code = 1;
} finally {
  server?.kill("SIGTERM");
  if (!keep) stopStack();
}
process.exit(code);
