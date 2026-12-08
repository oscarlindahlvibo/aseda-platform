#!/bin/sh
# Skapar stacken ~/aseda-supabase. KÖRS FÖRST EFTER GODKÄNNANDE. Rör inga andra stackar.
# Förutsätter att preflight.sh gått igenom och att den här katalogen finns på servern.
set -eu
SRC=$(cd "$(dirname "$0")" && pwd)
REF=${SUPABASE_REF:-self-hosted/v0.8.2}   # samma bas som jk-stacken
cd "$HOME"
sh "$SRC/preflight.sh" || { echo "Förkontrollen misslyckades, avbryter"; exit 1; }
[ -e aseda-supabase ] && { echo "aseda-supabase finns redan, avbryter"; exit 1; }

# Officiell setup. --skip-deps: Docker finns redan, inga paket installeras.
curl -fsSL "https://raw.githubusercontent.com/supabase/supabase/${REF}/docker/setup.sh" -o /tmp/aseda-setup.sh 2>/dev/null \
  || { echo "Hämta setup.sh manuellt: kopiera ~/jkprojekt/supabase/setup.sh"; cp "$HOME/jkprojekt/supabase/setup.sh" /tmp/aseda-setup.sh; }
sh /tmp/aseda-setup.sh --skip-deps --ref "$REF" --project-dir aseda-supabase -y
cd aseda-supabase
cp "$SRC/docker-compose.aseda.yml" .
chmod 600 .env
echo
echo "Nästa steg (manuella, med ägarens OK):"
echo "  1. Slå in värdena från $SRC/aseda.env.example i ~/aseda-supabase/.env"
echo "  2. docker compose config   # kontrollera, startar inget"
echo "  3. docker compose up -d"
echo "  4. sh $SRC/apply-migrations.sh"
echo "  5. sh $SRC/smoke-test.sh"
