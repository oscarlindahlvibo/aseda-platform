#!/bin/sh
# Kör supabase/migrations/*.sql i ordning mot supabase-aseda-db, en transaktion per fil,
# med migrationslogg. Avbryter vid första fel. Kör ALDRIG mot någon annan databas.
# Användning:  sh apply-migrations.sh [--dry-run] [migrationskatalog]
set -eu
DRY=0
[ "${1:-}" = "--dry-run" ] && { DRY=1; shift; }
DIR=${1:-"$(cd "$(dirname "$0")" && pwd)/../../supabase/migrations"}
[ -d "$DIR" ] || { echo "Hittar inte $DIR"; exit 1; }

if [ "$DRY" = "1" ]; then
  echo "TORRKÖRNING: inget körs. Migrationer som skulle köras i ordning:"
  for f in "$DIR"/*.sql; do echo "  $(basename "$f")"; done
  exit 0
fi

C=supabase-aseda-db
docker ps --format '{{.Names}}' | grep -qx "$C" || { echo "Container $C kör inte"; exit 1; }
PSQL="docker exec -i $C psql -U supabase_admin -d postgres -v ON_ERROR_STOP=1 -X -q"

echo "== Backup före migrering"
mkdir -p "$HOME/aseda-backups"
docker exec "$C" pg_dump -U supabase_admin -d postgres -Fc > "$HOME/aseda-backups/pre-migrate-$(date +%Y%m%d-%H%M%S).dump"

$PSQL -c "create schema if not exists supabase_migrations; create table if not exists supabase_migrations.schema_migrations (version text primary key, name text, applied_at timestamptz not null default now());"
for f in "$DIR"/*.sql; do
  base=$(basename "$f" .sql); ver=${base%%_*}
  already=$($PSQL -At -c "select 1 from supabase_migrations.schema_migrations where version='$ver'")
  if [ "$already" = "1" ]; then echo "hoppar över $base (redan körd)"; continue; fi
  echo "kör $base"
  { echo "begin;"; cat "$f"; echo; echo "insert into supabase_migrations.schema_migrations(version,name) values ('$ver','$base');"; echo "commit;"; } | $PSQL
done
echo "Klart."
