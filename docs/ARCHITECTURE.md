# Architecture

## Decision

The ERP is a Next.js application at the repository root. It has its own database and session model.

## Runtime

```text
Browser
  -> Next.js proxy refreshes the Supabase session with getClaims()
  -> Server Components and Server Actions
  -> Supabase with the user session and row-level security
  -> PostgreSQL

Server-only path
  -> MyInvois client
  -> LHDN identity service and e-Invoice API
  -> myinvois_exchanges audit rows
```

Business rules that affect books run on the server. The browser never receives the Supabase secret key or a MyInvois client secret.

Accounts receivable posting, receipt allocation, and sales order fulfilment are database functions. Fulfilment updates order quantities only. Revenue is recognized when the sales invoice is posted.

Accounts payable posting, payment allocation, and goods receipt are database functions. A goods receipt updates purchase-order quantities only and does not create a journal. A supplier payment debits supplier advances and credits bank. Allocation then debits accounts payable and credits supplier advances, with realised foreign exchange in the same transaction. Supplier credit notes store net, tax, and gross amounts separately. A standalone credit note reduces accounts payable when posted and stays unallocated until it is applied to a bill.

## Modules

| Module | Phase 0 responsibility |
| --- | --- |
| `src/app` | Routes, server actions, setup, authentication, and ERP screens |
| `src/lib/auth` | Session context and the permission catalogue |
| `src/lib/supabase` | Browser, server, proxy, and admin clients |
| `src/lib/accounting` | MYR decimal arithmetic, balance check, financial-year calendar |
| `src/lib/ops` | Cash sales, expenses, inventory, assets, equity, and financial statements |
| `src/lib/myinvois` | Official hosts, API client, status mapping, retry delay |
| `src/lib/crypto` | AES-256-GCM encryption for stored integration secrets |
| `supabase/migrations` | Versioned schema, RLS, and bootstrap functions |

## Tenancy

A user may belong to several companies. The active company is stored in an HTTP-only cookie and is accepted only when the user has an active membership. Branches belong to one company. A membership with no branch rows can access every branch of that company. Later posting will still stamp the branch on the journal.

## Accounting kernel

Phase 0 implements the rules that later posting must call:

- Parse MYR amounts as scaled integers derived from decimal strings.
- Reject a journal unless it has at least two lines and total debit equals total credit.
- Map a date to financial year 1 April–31 March and to period 1–12.

The journal tables themselves are deferred to Phase 1 so the ledger design can be approved with this foundation.

## MyInvois

The client logs in with the OAuth 2.0 client-credentials flow and reuses the token until shortly before expiry. Submission polling uses Get Submission, not per-document retrieval. A `202` submission response means the documents were accepted for processing, not that they are valid.

`myinvois_documents.lhdn_status` is independent of any future accounting posting status. The database rejects `valid` unless `validated_at` and the LHDN UUID are present.

## Deployment shape

Vercel hosts the Next.js app from the repository root. Supabase hosts PostgreSQL, Auth, and Storage. Production migrations and deployment require explicit approval.
