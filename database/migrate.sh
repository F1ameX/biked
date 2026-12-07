#!/bin/sh
# A session advisory lock serializes migration runners. SQL and version insert commit together.
set -eu
cd "$(dirname "$0")"
{
 echo 'SELECT pg_advisory_lock(52714021);'
 echo 'CREATE TABLE IF NOT EXISTS public.biked_migrations(name text PRIMARY KEY, applied_at timestamptz NOT NULL DEFAULT now());'
 for file in migrations/*.sql; do
  name=$(basename "$file")
  echo "SELECT NOT EXISTS(SELECT FROM public.biked_migrations WHERE name='$name') AS pending \gset"
  echo '\if :pending'
  echo 'BEGIN;'
  sed '/^BEGIN;$/d; /^COMMIT;$/d' "$file"
  echo "INSERT INTO public.biked_migrations(name) VALUES('$name');"
  echo 'COMMIT;'
  echo '\endif'
 done
 echo 'SELECT pg_advisory_unlock(52714021);'
} | psql -X -v ON_ERROR_STOP=1 "${DATABASE_URL:?DATABASE_URL is required}"
