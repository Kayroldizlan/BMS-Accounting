# Security design

## Secrets

| Secret | Where it lives | Browser |
| --- | --- | --- |
| Supabase URL and publishable key | `NEXT_PUBLIC_` environment variables | Yes, RLS still applies |
| Supabase secret or service-role key | Server environment | Never |
| MyInvois client id, client secret, signing certificate, and private key | AES-256-GCM ciphertext in `integration_credentials` | Never |
| `APP_ENCRYPTION_KEY` | Server environment | Never |
| `CRON_SECRET` | Server environment | Never |

`assertNoPublicSecrets` rejects known secret names if they are given a `NEXT_PUBLIC_` prefix. MyInvois exchange logs redact client ids, client secrets, bearer tokens, and access tokens.

## Authentication

Supabase Auth stores the session in cookies. The Next.js proxy calls `supabase.auth.getClaims()` on each matched request. Server code does not authorize from `getSession()`.

Sign-in and sign-up are server actions. Passwords are validated with Zod before they are sent to Supabase.

## Authorization

Permissions are checked twice:

1. Server actions and pages load the active membership and role grants.
2. PostgreSQL row-level security limits every company-scoped table to an active membership, and writes require the matching permission.

A user in company A cannot read company B. The local database test creates two companies and asserts that isolation.

Viewers cannot read audit events. Audit rows and MyInvois exchange rows reject update and delete through triggers.

## Company bootstrap

`create_company` is a security-definer function. It requires an authenticated user, creates the company, owner membership, head office, and default settings, and writes an audit event. The browser cannot insert a company row directly.

## Storage

The `company-documents` bucket is private. Object paths start with the company id. Read requires active membership. Write requires `settings.manage`. This storage migration is for a Supabase project and is not applied by the local PostgreSQL test.

## MyInvois

Sandbox and production use different hosts and different credentials. The client is marked `server-only`. A document remains unvalidated until LHDN returns `Valid`. Cancellation and rejection require `einvoice.cancel`. Only the server worker records LHDN results. `/api/cron/myinvois` requires `CRON_SECRET`.

## Accounts receivable

AR writes that change stock quantities or posted balances run in security-definer functions. Those functions set `search_path` to `public, pg_temp`, re-check the permission, and lock the document row. Functions that call `digest` set `search_path` to `public, extensions, pg_temp` so the unqualified call resolves whether `pgcrypto` is in `public` or `extensions`. Credit-limit overrides require `ar.credit.override` and write an audit event. Sales order fulfilment uses `ar.order.create` and does not post a journal.

Accounts payable writes run in security-definer functions with `search_path` set to `public, pg_temp`. Functions that call `digest` use `public, extensions, pg_temp`. Supplier bank details require `ap.bank_details.read` or `ap.bank_details.update`. A goods receipt does not post a journal. Supplier credit-limit overrides require `ap.credit.override` and write an audit event. Ordinary accountants do not receive that permission. AP API routes return typed outcomes and do not return database error text.

## What Phase 0 does not do

- It does not deploy.
- It does not apply migrations to a hosted database.
- It does not place sample financial records in any database.
