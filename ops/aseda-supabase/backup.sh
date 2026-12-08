#!/bin/sh
# Daglig backup av supabase-aseda-db. Lägg i cron, t.ex.:  17 3 * * *  sh ~/aseda-supabase/backup.sh
# Backupen ligger på samma server: kopiera även off-site (beslut återstår).
set -eu
mkdir -p "$HOME/aseda-backups"
f="$HOME/aseda-backups/daily-$(date +%Y%m%d).dump"
docker exec supabase-aseda-db pg_dump -U supabase_admin -d postgres -Fc > "$f"
find "$HOME/aseda-backups" -name 'daily-*.dump' -mtime +14 -delete
