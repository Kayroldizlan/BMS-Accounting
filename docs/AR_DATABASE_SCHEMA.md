# AR database schema

Phase 2 migrations are `202612230009` to `202612230011`. Phase 0 and Phase 1 migration files are unchanged.

## Configuration

| Table | Purpose |
| --- | --- |
| `payment_terms` | Company payment terms |
| `tax_codes` | Company tax codes and rates |
| `ar_settings` | AR, revenue, tax, bank, cash, advances, FX, and opening-equity accounts, plus supplier e-Invoice profile |

## Customers

| Table | Purpose |
| --- | --- |
| `customers` | Company customer master, unique customer code |
| `customer_contacts` | Contact persons |
| `customer_addresses` | Billing and shipping addresses |
| `customer_payment_terms` | Customer payment term |
| `customer_credit_limits` | Customer credit limit |
| `customer_notes` | Customer notes |

## Documents

`sales_quotations`, `sales_quotation_lines`, `sales_quotation_revisions`, `sales_orders`, `sales_order_lines`, `sales_invoices`, `sales_invoice_lines`, `sales_invoice_adjustments`, `sales_invoice_events`, `sales_credit_notes`, `sales_credit_note_lines`, `sales_debit_notes`, `sales_debit_note_lines`, `customer_receipts`, `customer_receipt_allocations`, `customer_refunds`, `customer_refund_allocations`, `customer_opening_batches`, `customer_opening_items`.

## MyInvois

`ar_myinvois_submissions` stores source document, environment, LHDN UUID, long ID, validation URL, and status. `ar_myinvois_attempts` stores each recorded attempt.

`journal_entries.source_id` links a posted journal to its AR source document.

Phase 2.1 adds `sales_order_fulfilments` and `sales_order_fulfilment_lines`, and allows `customer_credit_limits.credit_limit` to be null. `customer_credit_limit_conversions` records each Phase 2 zero limit, the original value, and the conversion to `NULL`. Fulfilment rows store `request_hash` and `request_canonical` so a reused idempotency key must match the original order, date, lines, and quantities.
