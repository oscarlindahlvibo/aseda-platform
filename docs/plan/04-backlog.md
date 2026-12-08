# 04 – Prioriterad backlog

Ägare: **C1** = Codex 1 (aseda-platform), **C2** = Codex 2 (barorder / Manager),
**C3** = Codex 3 (asedatruckmeet), **A** = arkitekt (Claude: beslut, granskning,
integrationstester). Prio P0 (nu) → P3. "DoD" = Definition of Done i README.

## P0 – Fundament (sprint 1, till 2026-12-22)

| ID | Uppgift | Ägare | Beroende | Klart när |
| --- | --- | --- | --- | --- |
| P0-01 | Huvudplan, briefar, kontraktsprocess | A | – | Denna mapp mergad i aseda-platform |
| P0-02 | Flytta frontend ur aseda-platform till asedatruckmeet (`integration` → repo-gren, pushad), ta bort `src/`,`public/`,Vite från platform, behåll `ops/`,`supabase/`,`docs/`,`scripts/` | C3 + C1 | – | Platform har noll React-kod; website bygger grönt; inget borttaget utan inventering (03) |
| P0-03 | Kontraktsunderlag: `docs/contracts/` med tabeller/vyer/RPC per schema + genererade TS-typer publicerade som paket/fil | C1 | – | C2/C3 kan importera typer; CI misslyckas om kontrakt driver |
| P0-04 | Outbox-händelser (`core.outbox`) + dispatcher (Edge/cron), händelsekatalog (02) | C1 | – | Test: sponsoravtal → händelse → konsument kör |
| P0-05 | Migrera produktionsdata Barorder → nya DB (skript + torrkörning mot kopia + verifieringsrapport med radantal) | C1 | P0-03 | Rapport matchar radantal i 03; ingen skrivning i delade DB:n |
| P0-06 | Barorder-säkerhet: alla `anon`-policys och klient-PIN/hashning bort ur appen (ersätts av Auth + PIN-edge) – i **nya** appen; gamla appen fryses vid cutover | C2 | P0-05 | Penetrationstest: anon kan inte läsa/skriva något utanför `pub` |
| P0-07 | Staging-stack (`aseda-stg`) + CI som kör migrationer + integrationstester | C1 + A | – | CI grön på PR |
| P0-08 | Gemensamt designsystem (tokens, komponenter, tillstånd) i barorder; mobil/desktop-layout | C2 | – | Alla befintliga adminmoduler använder det |
| P0-09 | Logotyp-pipeline i drift (wasm i edge-runtimen eller alternativ) | C1 | – | Uppladdning i Manager → publik logotyp utan manuellt steg |
| P0-10 | Pretix: egen instans `pretix.vibogruppen.se` (beslutat). Skapa organizer "Åseda Truckmeet" + event 2027, read-token (`PRETIX_TOKEN_READ`), webhook-proxy som signerar, worker-schema | A + användare | – | Webhook och worker kör mot organizern; order syns i `ticketing.*` |

## P1 – Kärnflöden (sprint 2–6, till 2027-03-05)

| ID | Flöde | C1 (backend) | C2 (Manager) | C3 (sajt/portal) | Klart när |
| --- | --- | --- | --- | --- | --- |
| P1-01 | **VF1** Ledningscentral + roller | `core.dashboard_*` vyer/RPC, roll-/behörighetshantering, inbjudan | Startsida, användar- och rollhantering, notiscentral | – | Admin ser riktiga siffror; ny användare får bara sin roll (test per roll) |
| P1-02 | **VF2** Projektplanering | uppgifter, arbetsområden, beroenden, risker, tillstånd, dokument (Storage), `overdue`-jobb | Brädor/lista/Gantt-light, checklistor, filer, beroenden, tillståndsregister | – | Flödet i 02 körs i test; försenad uppgift ger notis |
| P1-03 | **VF3** Sponsoravtal → allt | `deal.won`-konsumenter: faktura, voucher, reklamplats, uppgifter, profilutkast | Avtals-/faktura-/motprestationsvyer, granskning | Publik sponsorlista, sponsorlänk för logotyp | Avtal signerat ger alla följdobjekt automatiskt; sponsor syns på sajten efter granskning |
| P1-04 | **VF5** Funktionärer | rekrytering, tillgänglighet, schema, personalliggare-regler | Rekrytering, schemaläggning, publicering | Anmälningsformulär | Anmälan → schema → notis → in/utcheckning → liggare |
| P1-05 | **VF4** Truck/utställare | `truck`-flöde, startnummer, QR, platstilldelning, tävling | Granskning, platskarta, tävling | **Deltagarportal**: anmälan, profil, QR, status | Anmälan → godkänd → plats → incheckning |
| P1-06 | **VF6** Biljetter | worker/webhook, orders, check-in-API | Orderlista, incheckning | Biljettsida/widget | Köp i Pretix-test → order i Manager → incheckad |
| P1-07 | **VF13a** Barorder-port, del 1: bar/kök/ärenden/lager på `bar.*` | `bar`-schema komplettering, realtime-publikationer, RLS | Alla personalvyer på Auth-sessioner + PIN-inloggning | – | Funktionsparitet med gamla appen (checklista i 03), 963 ordrar migrerade |

## P2 – Utökade flöden (sprint 7–10, till 2027-05-14)

| ID | Flöde | Klart när |
| --- | --- | --- |
| P2-01 | **VF7** Artister/program (C1+C2+C3) | Publicerat program uppdaterar sajt + personalscheman + skärm samtidigt |
| P2-02 | **VF8** Karta/område (C1+C2+C3) | Kartversion per event, truckplatser från VF4 syns publikt |
| P2-03 | **VF9** Hemsidesadministration (C1+C2+C3) | Utkast → förhandsvisning → granskning → publicering → återställ version |
| P2-04 | **VF10** Ekonomi/leverantörer/inköp (C1+C2) | Budget vs utfall på ledningscentralen från riktiga rader |
| P2-05 | **VF12** Kommunikation/dokument (C1+C2) | Notiser (push + e-post), dokumentbibliotek med behörighet |
| P2-06 | **VF11** Årsöverföring (C1+C2) | `rollover_event(2026→2028-test)` körs i test, historik oförändrad |

## P3 – Driftläge och härdning (sprint 11–14, till 2027-06-18)

| ID | Uppgift | Ägare |
| --- | --- | --- |
| P3-01 | **VF13b** driftläge: offline-kö, Realtime-skärmar, Capacitor-builds, snabba vyer | C2 |
| P3-02 | Lasttest (biljettsläpp, 200 samtidiga personal, beställningstopp) | C1 + A |
| P3-03 | Säkerhetsgenomgång, pentest, RLS-matris för alla roller | A + C1 |
| P3-04 | Cutover: gamla Barorder och Bolt-admin avvecklas, DNS | A |
| P3-05 | Repetition ("generalrepetition") dag före: full dummy-event | Alla |
| P3-06 | Backuprestore-övning, katastrofplan | C1 |

## Beroendekarta (förenklad)

```
P0-03 kontrakt ─┬─> P1-01..P1-07 (alla)
P0-04 outbox ───┴─> P1-03 VF3, P1-05 VF4, P2-01 VF7
P0-05 data ─────> P0-06 säkerhet ─> P1-07 Barorder-port ─> P3-04 cutover
P0-02 repo ─────> alla C3-uppgifter
P0-09 logotyp ──> P1-03 VF3 (sponsorpublicering)
P0-10 Pretix ───> P1-06 VF6
```

## Acceptanskriterier – gemensamma

Varje flöde godkänns av arkitekten först när:
1. **Slut-till-slut-test** finns och är grönt (Playwright eller motsvarande mot staging) för huvudscenariot och de viktigaste felscenarierna.
2. **Behörighetstest per roll**: tillåtna och förbjudna operationer (RLS-matris).
3. **Validering och felhantering** i UI och databas; användaren ser begripliga felmeddelanden, inga tysta fel.
4. **Inga mockdata** i produktionsbygget (CI-kontroll).
5. **Offentlig läckage-test**: `anon`-klient kan inte läsa privat/opublicerat för flödets tabeller.
6. **Audit**: ändringar loggas; publicering har versionshistorik.
7. **Dokumentation** av flödet uppdaterad (denna plan + användarhandledning på svenska).

## Specifika acceptanskriterier (urval)

**VF3 Sponsoravtal**: skapa deal i Manager → markera `won` med paket → databasen har
(a) fakturaunderlag med rätt belopp/moms, (b) voucher-uppgifter för X fribiljetter
i Pretix-kön, (c) reklamplatser reserverade, (d) motprestationsuppgifter med ansvarig
och deadline, (e) sponsorprofilutkast. Sponsor laddar upp logotyp via länk → processad
→ profil i granskning → publicera → syns i `pub.sponsors` och på sajten; en
`anon`-läsning före publicering ger 0 rader.

**VF4 Truck**: anmälan via portal utan konto (e-postverifiering), validering av
fält/bilder, spam-skydd; admin godkänner; trucken får startnummer och QR; scan i appen
checkar in; publik profil visas först när den publicerats.

**VF5 Funktionär**: konflikt (dubbelbokad person, överskriden arbetstid) blockeras;
schema publiceras → notis; personalliggare kan exporteras för kontrollbesök.

**VF13 Barorder**: kök ser ny beställning < 2 s i Realtime; offline-beställning köas och
synkas utan dubbletter; samtliga 963 historiska ordrar finns i `bar.kitchen_orders`.
