# 03 – Funktionsinventering (2026-12-08)

Syfte: ingen fungerande funktion eller historisk data får försvinna. Status:
**Prod** = används i produktion idag, **Ny** = byggd i nya stacken men ej
verifierad end-to-end, **Saknas** = finns inte.

## Produktionsdata i den delade databasen (VI-HEM-stacken, `supabase.asedatruckmeet.se`)

Exakta radantal, kontrollerade 2026-12-08. Dessa **måste** migreras och
verifieras innan de gamla apparna stängs. Rör inte den delade databasen
destruktivt – den tillhör även andra projekt.

| Tabell | Rader | Mål i nya stacken |
| --- | ---: | --- |
| `public.kitchen_orders` | 963 | `bar.kitchen_orders` (event 2026) |
| `public.restock_requests` / `_items` | 98 / 125 | `bar.restock_*` |
| `public.schedule_people` | 55 | `core.persons` + `staff.*` |
| `public.schedule_entries` / `_positions` | 27 / 11 | `staff.shifts`, `staff.positions` |
| `public.products` | 24 | `bar.products` |
| `public.shopping_items` | 15 | `bar.shopping_items` |
| `public.users` | 13 | `core.profiles` (personal) – **PIN/lösen migreras inte; nya PIN genereras** |
| `public.push_subscriptions` | 11 | `bar.push_subscriptions` (kräver återregistrering) |
| `public.planning_tasks` | 9 | `event.tasks` |
| `public.locations` | 4 | `bar.locations` |
| `truckmeet.sponsors` | 62 | **Klar**: finns i `core.organizations` + `sponsor.*` (2026/2027) |
| `truckmeet.events` / `site_settings` / `vote_settings` | 1/1/1 | `core.events` / `cms.site_settings` / `truck.vote_settings` |
| `truckmeet.visit_info_sections` / `faq_*` / `history_items` | 6 / 4+2 / 3 | `cms.*` |
| `staff_ledger_entries`, `admin_chat_messages`, trucks, artists, news, program | 0 | – |

Övriga tabeller i `truckmeet` har 0 rader. Slutlig kontroll görs om
(`scripts/prod-data-check.sql`) omedelbart före cutover.

## Repo: `barorder` (personalappen, live på personal.asedatruckmeet.se)

| Funktion | Status | Not |
| --- | --- | --- |
| Rollval, PIN-/lösenordsinloggning | Prod, **osäker** | Osaltad SHA-256 i klient, `anon`-policys; ersätts av Auth + PIN-Edge Function |
| Barbeställningar/ärenden (RequestForm, Dashboard, History) | Prod | Port till `bar.*` |
| Kök (KitchenDashboard, KitchenDisplay) | Prod | Realtime, port |
| Serveringsansvarig, StaffDashboard | Prod | Port |
| Lager/inköp (restock, shopping_items) | Prod | Port |
| Schema (ScheduleDisplay, schedule_*) | Prod | Ersätts av `staff.*` schema |
| Personalliggare (StaffLedgerDashboard) | Prod (0 rader) | Port till `staff.attendance_*` |
| Planering (EventPlanningDashboard) | Prod (9 uppgifter) | Ersätts av `event.tasks` |
| Informationsskärm (ExhibitionDisplay) | Prod | Port, drivs av `pub`/Realtime |
| Adminchatt, push (web + native), Capacitor iOS/Android | Prod | Port, håll native-konfig |
| Demoläge (`demoSupabase.ts`) | Prod | Behålls bakom `VITE_DEMO` |
| **Adminskal, sponsor-CRM, funktionärer, biljetter, truckar** | **Ny** (branch `integration`) | Körs på admin.asedatruckmeet.se, verifierat: inloggning + TOTP |

## Repo: `asedatruckmeet` (hemsidan, live på asedatruckmeet.se)

Live-versionen är fortfarande den gamla. Branch `integration` (levereras till detta repo, P0-02):

| Funktion | Status |
| --- | --- |
| Publika sidor: start, om, program, artister, truckar/profil, sponsorer, karta, galleri, nyheter, FAQ, regler, besöksinfo, kontakt | Ny (läser `pub`) – ej verifierad mot stacken |
| Biljetter/butik (`ShopPage`, Pretix-widget) | Delvis (`pretix-shop` edge saknas i gamla) |
| Mina sidor/inloggning | Skal |
| Deltagarportal (truckanmälan) | **Saknas** |
| Bolt-admin (`/admin/*`: CMS, events, sponsorer, karta, artister, röstning, inställningar, truckar, ordrar) | Gammal – ska ersättas av Manager, **inventeras innan borttagning** |

## Repo: `aseda-platform`

| Del | Status |
| --- | --- |
| Migrationer `0000–0600` (core, sponsor, staff, ticketing, integration, edge, event/cms) | Körda på stacken, 377 PGlite-kontroller gröna |
| Edge: `pin-login` (verifierad svarar), `pretix-webhook` (svarar, signatur krävs), `pretix-worker` (saknar env), `logo-pipeline` (wasm-sökväg fungerar inte) | Delvis |
| `bar`-schema | Skal finns, port av Barorder-data/flöden saknas |
| `truck`-schema | Finns, flöde saknas |
| Outbox/automatiska händelser | **Saknas** |
| `rollover_event` | **Saknas** |
| Serverdrift (`ops/`), backup, nginx | Klart |
| Frontend (`src/`) | Tillfälligt här, flyttas |

## Pågående branches (ingen pushad förrän nu)

- `aseda-platform/main` = website `integration` (inkl. frontend).
- `barorder` lokal `integration` + `codex/admin-*`.
- `asedatruckmeet`: `cleanup/remove-legacy-next` (förslag 00–06, AGENTS.md).
Efter P0-02 ligger allt som grenar på respektive repo.
