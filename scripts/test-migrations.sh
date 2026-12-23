#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DB_NAME="erp_phase0_test"

if ! sudo -u postgres psql -c "SELECT 1" >/dev/null 2>&1; then
  if command -v pg_ctlcluster >/dev/null 2>&1; then
    for cluster in /usr/lib/postgresql/*; do
      version="$(basename "$cluster")"
      sudo pg_ctlcluster "$version" main start || true
    done
  fi
  sudo service postgresql start || true
fi

sudo -u postgres psql -v ON_ERROR_STOP=1 -c "DROP DATABASE IF EXISTS ${DB_NAME};"
sudo -u postgres psql -v ON_ERROR_STOP=1 -c "CREATE DATABASE ${DB_NAME};"
sudo -u postgres psql -v ON_ERROR_STOP=1 -d "${DB_NAME}" -f "${ROOT}/tests/sql/supabase_stub.sql"
sudo -u postgres psql -v ON_ERROR_STOP=1 -d "${DB_NAME}" -f "${ROOT}/supabase/migrations/202612230001_phase0_foundation.sql"
sudo -u postgres psql -v ON_ERROR_STOP=1 -d "${DB_NAME}" -f "${ROOT}/supabase/migrations/202612230002_phase0_security.sql"
sudo -u postgres psql -v ON_ERROR_STOP=1 -d "${DB_NAME}" -f "${ROOT}/tests/sql/rls_assertions.sql"

echo "Phase 0 migration and RLS tests passed."
