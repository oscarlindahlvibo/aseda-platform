# Åseda Truckmeets egen Supabase-stack

Förberett 2026-12-08. **Inget av detta är körts mot servern.** Allt här är mallar och skript som körs först efter ägarens godkännande.

## Varför en egen stack
Den delade Supabasen (`atm-personal-supabase`, PostgreSQL 15) är VI-HEM:s produktionsdatabas med öppen registrering och cirka 168 inloggningar. Plattformen kräver stängd registrering, TOTP för admin och PostgreSQL 17. Därför får Åseda en egen stack efter samma mönster som `jk`, `viktio` och `accounted` på `vibo-server`. Gamla `truckmeet`-schemat och barorders tabeller i den delade databasen (alla tomma enligt statistik) lämnas orörda.

## Innehåll
| Fil | Syfte |
|---|---|
| `preflight.sh` | Förkontroll, bara läsning: portar, disk, minne, Docker, DNS |
| `install.sh` | Skapar `~/aseda-supabase` med officiell self-hosted-bas (`self-hosted/v0.8.2`, samma som jk) |
| `docker-compose.aseda.yml` | Overlay: containernamn `supabase-aseda-*`, portar bundna till 127.0.0.1 |
| `aseda.env.example` | Värden att lägga i stackens `.env` (inga hemligheter) |
| `nginx-api.asedatruckmeet.se.conf` | Mall för reverse proxy, Studio exponeras inte |
| `apply-migrations.sh` | Kör `supabase/migrations/*.sql` i ordning, med backup och migrationslogg (`--dry-run` finns) |
| `smoke-test.sh` | Anon når bara `pub`, registrering stängd, `audit`/`private` dolda |
| `backup.sh` | Daglig `pg_dump`, 14 dagars rotation |

## Portar (127.0.0.1)
API 58000, Postgres/pooler 55432, transaktionspooler 56543. Kontrollerade fria 2026-12-08, och `preflight.sh` kontrollerar igen. Redan upptagna: 25432–28000 (jk), 35432–38000 (viktio), 45432–48000 (accounted-stg).

## Ordning (varje steg kräver ägarens OK)
1. `sh preflight.sh` (läsning).
2. DNS: skapa `api.asedatruckmeet.se` → serverns IP. (Namnet är ett förslag.)
3. `sh install.sh` skapar katalogen och genererar hemligheter.
4. Lägg in värden från `aseda.env.example` i `~/aseda-supabase/.env`, och kör `docker compose config` för kontroll.
5. `docker compose up -d`.
6. `sh apply-migrations.sh --dry-run`, sedan utan flagga.
7. nginx-vhost + `certbot --nginx -d api.asedatruckmeet.se`.
8. `sh smoke-test.sh`.
9. Skapa första admin (manuellt via Studio/SQL, med TOTP), registrera `backup.sh` i cron.
10. Peka `VITE_SUPABASE_URL` i hemsidan och appen på nya adressen.

## Ej verifierat
- Ingen Docker lokalt: compose-filen är inte provkörd (`docker compose config` körs första gången på servern, i steg 4).
- Migrationerna är bara testade i PGlite. Första riktiga körning mot `supabase/postgres:17` kan visa fel. Stacken är ny, så den kan nollställas och köras om.
- Edge-funktionerna: `verify_jwt=false` krävs för PIN-login, Pretix-worker och troligen Pretix-webhooken (Pretix kan inte skicka JWT). Hur det styrs i self-hosted edge runtime ska bekräftas vid steg 5. Se `docs/EDGE_FUNCTIONS.md`.
- Logotypfunktionen kräver att `magick.wasm` medpaketeras.
- Off-site-backup är inte löst: `backup.sh` ligger på samma server.
- `backup.sh` raderar egna gamla `daily-*.dump` (äldre än 14 dagar) i `~/aseda-backups`.
