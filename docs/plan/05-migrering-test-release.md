# 05 – Migrering, test och release

## Migreringsplan

Princip: **kopiera, verifiera, växla, behåll.** Inget raderas i den delade
databasen (`supabase.asedatruckmeet.se`, VI-HEM) – den tillhör andra projekt.

1. **Inventering** (klar, se 03). Slutkontroll innan cutover:
   `scripts/prod-data-check.sql` (läser radantal och max(updated_at)).
2. **Torrkörning**: ta en `pg_dump` av `public`/`truckmeet`-tabellerna (läsning),
   kör migreringsskript mot staging. Verifieringsrapport: radantal, checksummor
   per tabell, stickprov av ordrar/personer.
3. **Nycklar och personer**: `public.users` (13) blir `core.profiles` + `core.persons`
   (staff). **PIN och lösenordshashar migreras inte**; nya koder/PIN genereras och
   delas ut en gång. Push-prenumerationer (11) kräver omregistrering.
4. **Cutover (helg utan evenemang, maj–juni 2027)**: frys gamla appen (read-only
   banner), slutlig delta-migrering, växla DNS `personal.asedatruckmeet.se` →
   nya Manager/appen, behåll gamla bygget och databasen i 90 dagar.
5. **Hemsidan**: nya `asedatruckmeet` driftsätts först när `pub`-flödena är gröna.
   Gamla sajten ligger kvar i bakåtläge under 30 dagar.
6. **Avveckling**: Bolt-admin (`/admin/*`) tas bort först efter att varje sida
   har motsvarighet i Manager (checklista i 03). Gamla `truckmeet`-schemat i
   delade DB:n arkiveras (dump till backup), inte droppas, utan skriftligt OK.

## Testplan

| Nivå | Vad | Var | När |
| --- | --- | --- | --- |
| Enhet/SQL | PGlite: constraints, funktioner, RLS-grunder | CI i platform | Varje PR |
| Kontrakt | Typer genererade från schema matchar frontends användning; vy/RPC-signaturer | CI i alla repon | Varje PR |
| Integration | Riktig Supabase (staging): Auth, PostgREST, Storage, Realtime, Edge Functions | `aseda-stg` | Varje PR till main + nattligt |
| Behörighetsmatris | Varje roll × varje tabell/RPC: tillåtet/förbjudet | Staging | Varje ändring av RLS |
| Publik läckage | `anon`-klient försöker läsa privat/opublicerat | Staging | Varje ändring av `pub` |
| E2E | Playwright: VF1–VF13 huvudscenarier och felvägar | Staging | Per flöde, nattligt |
| Offline/driftläge | Nätverk av/på, dubbletter, konfliktlösning | Enhet + simulator | P3 |
| Last | Biljettsläpp, beställningstopp, 200 inloggningar | Staging | P3 |
| Restore | Återställ från restic till staging, verifiera | Staging | P3 + före event |

Ansvar: C1 bygger testinfrastrukturen (staging, fixtures, behörighetsmatris);
C2/C3 skriver E2E för egna flöden; A kör hela sviten innan merge till `main`
och innan varje release.

## Releaseplan

| Milstolpe | Datum | Innehåll | Grind |
| --- | --- | --- | --- |
| M0 Fundament | 2026-12-22 | P0 klart, repon ombyggda, data migrerad i staging | Rapport + CI grön |
| M1 | 2027-01-31 | VF1, VF2, Barorder-säkerhet; Manager ersätter planering i gamla appen | E2E VF1/VF2 |
| M2 | 2027-02-28 | VF3 sponsor, VF5 funktionärsrekrytering | E2E + pubtest |
| M3 | 2027-04-02 | VF4 truckportal öppnar, VF6 biljetter live | Pretix prod-token |
| M4 | 2027-05-14 | VF7, VF8, VF9, VF10, VF12 | E2E, publiceringsflöde |
| M5 | 2027-05-31 | VF13 komplett, VF11, cutover Barorder | Paritet mot 03 |
| M6 | 2027-06-18 | Härdning, last, säkerhet, repetition | Godkänd checklista |
| Event | 2027-07-02–04 | Driftläge. Frysning av kod från 06-25 (endast hotfix) | – |

Riskreserv: 3 veckor mellan M5 och eventet. Om en milstolpe glider skär vi
**bredd** (P2/P3-innehåll) inte kvalitet eller säkerhet.

## Öppna beslut (användaren)

1. ~~Pretix~~ **Beslutat 2026-12-08: egen instans** `https://pretix.vibogruppen.se` (systemd på servern, delad med Vibo). Kvar: egen organizer för Truckmeet, read-token och webhook-proxy (P0-10).
2. Sponsorpriser/paket och mål för 2027.
3. Vilka roller kräver MFA (nu: alla adminroller).
4. Juridik: personalliggare, moms på sponsring, GDPR-gallring.
5. Eventtider (portar, dagar) för 2027.
