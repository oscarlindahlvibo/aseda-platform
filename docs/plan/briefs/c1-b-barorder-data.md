UPPDRAG Codex 1 (aseda-platform) – B: Barorder-data och bar-schema (P0-05)
Worktree: aseda-p1 (samma branch, efter uppdrag A). 

Bakgrund: produktionsdata finns i den delade databasen (se docs/plan/03-funktionsinventering.md): kitchen_orders 963, restock_requests 98 (+items 125), schedule_people 55, schedule_entries 27, schedule_positions 11, products 24, shopping_items 15, users 13, push_subscriptions 11, planning_tasks 9, locations 4. Gammalt schema finns i barorders migrationer: /Users/oscaranderson/Claude Code/barorder-wt-int/supabase/migrations/*.sql (läs, ändra inte).

1. Analysera gap: vad av det gamla finns/saknas i bar.*, staff.*, event.* och core.persons/profiles i aseda-platforms migrationer. Skriv docs/migration/barorder-mapping.md (tabell → tabell, kolumn → kolumn, transformationer, vad som INTE migreras och varför, t.ex. PIN/lösenordshashar).
2. Migration(er) som kompletterar bar-schemat så att alla gamla funktioner kan portas (beställningar/ärenden med prioritet och typer, kök, lager/restock, inköpslista, platser/produkter, adminchatt, push-prenumerationer/native tokens, informationsskärm). RLS via core.has_permission, bara skrivrätt för rätt roll, event_id på allt, Realtime-publikation. Inga anon-policys.
3. scripts/migrate-barorder/: Node-skript (ESM, inga hemligheter) som läser en JSON/CSV-export av gamla tabeller (format dokumenterat) och producerar ren SQL (INSERT … ON CONFLICT DO NOTHING) mot nya scheman för ett angivet event. Idempotent. users → core.profiles/persons (staff) utan lösenord/PIN, med lista över vilka som behöver ny kod. Mappa gamla roller → nya roller.
4. scripts/migrate-barorder/verify.mjs som jämför radantal och checksummor mellan export och mål efter körning, och skriver en rapport (markdown).
5. scripts/prod-data-check.sql: skrivskyddad SQL som räknar rader i alla relevanta tabeller i gamla DB:n (för slutkontroll före cutover).
6. PGlite-test: bygg ett gammalt schema (från barorders migrationer) med fixturdata, kör hela kedjan, verifiera radantal och några stickprov.
Klart när: kedjan går grönt i PGlite, mappningsdokument och verifieringsrapport finns, inga ändringar mot riktiga databaser.
