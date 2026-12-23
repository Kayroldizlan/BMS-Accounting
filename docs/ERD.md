# Database ERD

Phase 0 tables are implemented. Ledger tables are designed here and will be migrated in Phase 1 after approval.

Phase 3 adds company-scoped suppliers, purchase requisitions, purchase orders, goods received notes, supplier bills, supplier adjustments, supplier credit allocations, requisition conversions, supplier payments, payment allocations, and supplier opening balances. Those documents post through the existing journal tables.

```mermaid
erDiagram
  auth_users ||--|| profiles : has
  profiles ||--o{ memberships : joins
  companies ||--o{ memberships : grants
  companies ||--o{ branches : owns
  companies ||--|| company_settings : configures
  companies ||--o{ integration_credentials : stores
  companies ||--o{ audit_events : records
  companies ||--o{ accounting_periods : calendars
  companies ||--o{ document_sequences : numbers
  companies ||--o{ myinvois_outbox : queues
  companies ||--o{ myinvois_exchanges : audits
  companies ||--o{ myinvois_documents : tracks
  roles ||--o{ memberships : assigned
  roles ||--o{ role_permissions : grants
  permissions ||--o{ role_permissions : included
  memberships ||--o{ membership_branches : restricts
  branches ||--o{ membership_branches : scopes
  myinvois_outbox ||--o{ myinvois_exchanges : produces

  companies {
    uuid id PK
    text legal_name
    char base_currency
    smallint fiscal_year_start_month
  }
  branches {
    uuid id PK
    uuid company_id FK
    text code
    boolean is_head_office
  }
  memberships {
    uuid id PK
    uuid company_id FK
    uuid user_id FK
    text role_code FK
    text status
  }
  audit_events {
    uuid id PK
    uuid company_id FK
    text action
    jsonb before_state
    jsonb after_state
  }
  myinvois_documents {
    uuid id PK
    uuid company_id FK
    text internal_reference
    text lhdn_status
    timestamptz validated_at
  }
```

## Phase 1 ledger design, not yet migrated

```mermaid
erDiagram
  companies ||--o{ accounts : owns
  companies ||--o{ journals : owns
  accounting_periods ||--o{ journals : contains
  journals ||--o{ journal_lines : balances
  accounts ||--o{ journal_lines : posts
  journals ||--o| journals : reverses

  journals {
    uuid id PK
    uuid company_id FK
    text reference
    text status
    date posting_date
    uuid reversal_of FK
  }
  journal_lines {
    uuid id PK
    uuid journal_id FK
    uuid account_id FK
    numeric debit
    numeric credit
  }
  accounts {
    uuid id PK
    uuid company_id FK
    text code
    text account_type
  }
```

Phase 1 stores journal amounts as `NUMERIC(20,4)`. A posted journal is immutable. A correction inserts a reversal journal.

Phase 2 stores customers, sales orders, invoices, receipts, and allocations. Phase 2.1 adds sales order fulfilment records. Fulfilment does not create journal lines.
