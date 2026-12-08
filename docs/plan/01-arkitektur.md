# 01 – Beslutad arkitektur

## Tre repon, två användarprodukter

| Repo | Roll | Äger |
| --- | --- | --- |
| `aseda-platform` | Backend och kontrakt. **Ingen produktionsfrontend.** | Alla databasmigrationer, RLS/behörigheter, gemensam affärslogik (SQL-funktioner/RPC), Edge Functions, integrationer (Pretix, e-post, push), Storage-policys, serverdrift (`ops/`), kontraktsdokument och integrationstester |
| `asedatruckmeet` | **Publik produkt**: hemsida, biljettförsäljning, deltagarportal, Mina sidor | Allt som besökare, truckägare, utställare och sponsorer ser och använder |
| `barorder` | **Intern produkt "Truckmeet Manager"**: administration (desktop) + personalapp (mobil, Capacitor) + operativt driftläge | All intern användning: planering, sponsor-CRM, funktionärer, truckar, biljetter, program, hemsidesadministration och barorder/kök/lager/schema/personalliggare |

Frontend som i dag ligger i `aseda-platform` (`src/`, `public/`, Vite-konfiguration)
är en **tillfällig placering**. Den flyttas till `asedatruckmeet` (se backlog
P0-02) och tas sedan bort från `aseda-platform`. Backend-kod i `aseda-platform`
innehåller aldrig React.

## Gemensam backend

En Supabase (självhostad, `api.asedatruckmeet.se`). Schemas:
`core` (events, profiler, roller, behörigheter, personer, organisationer, filer),
`event` (planering, uppgifter, budget, leverantörer, artister, program, karta),
`cms` (innehåll med utkast/versioner/granskning), `staff` (rekrytering,
tillgänglighet, schema, personalliggare), `bar` (beställningar, kök, lager,
inköp, chatt, notiser), `sponsor`, `ticketing`, `truck` (anmälan, profil, plats,
tävling), `audit`, `pub` (enda schema som anon läser), `private`.

Regler:
- Auktorisering sker **alltid** i databasen (RLS och `core.has_permission`),
  aldrig bara i klienten.
- `anon` får bara läsa `pub`-vyer. Skrivning från anonyma/publika flöden går via
  RPC eller Edge Function med validering och hastighetsbegränsning.
- Roller kräver MFA (aal2) enligt `core`-modellen. Personalinloggning via
  kod+PIN (Edge Function `truckmeet-staff-pin-login`), aldrig PIN/hash i klienten.
- Alla skrivningar auditeras (`audit.log_change`).
- Hemligheter finns bara i serverns `.env`, aldrig i repot eller `VITE_*`.

## Gränssnitt mellan repona (kontrakt)

1. **Databaskontrakt**: tabeller, vyer, RPC-signaturer. Dokumenteras i
   `docs/contracts/` (genereras/underhålls av Codex 1). Frontends använder
   genererade typer (`supabase gen types`) från `aseda-platform`.
2. **Publika vyer** (`pub.*`): enda läsgränssnittet för asedatruckmeet. Ny publik
   data kräver en ny vy + test att opublicerat/privat inte läcker.
3. **Edge Function-API**: dokumenterade med request/response/felkoder.
4. **Händelser**: affärshändelser (sponsoravtal signerat, trucken godkänd,
   program publicerat) skrivs till en outbox-tabell (`core.outbox`) som
   Edge Functions/Realtime konsumerar. Frontends anropar inte varandra.

### Kontraktsregler

- Migrationer är append-only, `YYYYMMDDHHMM_<schema>_<namn>.sql`, unika prefix.
- Brytande ändring (kolumn/RPC/vy som frontends använder) kräver: ett ärende i
  `docs/plan/04-backlog.md`, arkitektens OK, och en övergångsperiod där både
  gammal och ny form fungerar.
- Endast Codex 1 skriver migrationer. Codex 2 och 3 **begär** ändringar genom
  en fil i `docs/contracts/requests/<datum>-<namn>.md` med behov och förslag.
  Codex 1 levererar inom samma arbetsdag (se SLA i briefen).

## Eventbaserad modell

Allt utom personer, organisationer och användarkonton hänger på `event_id`.
Nästa år skapas genom `core.rollover_event(from, to, options)` (backlog VF-11),
som kopierar planering, budget, mallar, arbetsområden, schema-mallar, karta och
checklistor utan att ändra historiken. Publicerat innehåll och försäljning
kopieras aldrig.

## Driftlägen i appen

- **Planeringsläge** (före evenemanget): fullständig administration på desktop.
- **Driftläge** (evenemangsveckan och under evenemanget): förenklade, snabba
  mobilvyer; offline-kö för beställningar/incheckning; tydlig anslutningsstatus;
  Realtime för kök/bar/skärmar. Läget är en funktion av eventets `stage` och
  användarens roll, inte en separat app.

## Driftmiljöer

- **Produktion**: `api.asedatruckmeet.se` (denna stack). Backup: RAID + restic
  till Google Drive (se `ops/aseda-supabase`).
- **Test/staging**: separat databas på samma server (nytt schema-prefix är inte
  tillåtet; använd egen Compose-stack `aseda-stg` när integrationstester körs).
  CI kör PGlite-tester; stack-tester körs av arkitekten mot staging.
