# 00 – Översikt och sammanhållen plan

Sammanställning av förslag 01–06 (skrivna av separata analysagenter, ingen kod körd). Vid konflikt mellan dokumenten gäller detta dokument, därefter 06 (databas/auth).

## Beslutad arkitektur
- **Hemsidan** (detta repo) = publik, läser bara publicerad data via `pub`-vyer. **Appen** (barorder) = personalens arbete + enda administrationen av event och hemsida.
- **En** self-hosted Supabase, flera Postgres-scheman (se 06). Inget är i drift, så omstart från noll med ny baslinje.
- Supabase Auth för alla. Ingen öppen signup. Admin = lösenord + TOTP. Funktionärer utan e-post = skuggkonton + PIN via edge function. Displayer = enhetskonton.
- Behörighet i databasen: `core.has_permission(perm, event_id)` i RLS. Klienten är bara UI.
- Pretix förblir source of truth för biljetter. Shop = hybrid: hemsidan visar produkter/kvar-status från Supabase, köp sker i Pretix-widgeten.

## Konflikter mellan förslagen och hur de löses
| Fråga | Förslagen säger | Beslut |
|---|---|---|
| Schemanamn | 02/03/04/05 skissar i `truckmeet`, 06 i `core/event/cms/staff/bar/sponsor/ticketing/truck/audit/pub` | 06 gäller. Tabellnamn i övriga förslag flyttas till motsvarande schema vid implementation. |
| Vem äger migrationerna | 02: hemsidans repo, 05: appens repo, 06: eget backend-repo | Ett enda ägarställe. Rekommendation: nytt repo `aseda-platform` med `supabase/`. Skapas först efter ägarens OK. Tills dess ligger allt under `supabase/` i detta repo, en migration per ändring. |
| Eventmodell | foundation-migrationen (Prisma/CamelCase) vs Bolt (`events`, snake_case) | snake_case. Foundation-tabellerna tas bort efter kodsökning (06 uppg. 12). |
| Sponsortabeller | 01: `sponsor_companies`, `sponsor_deals`; 02 antar samma | Behåll namnen, men lägg dem i schemat `sponsor`. Funktionen `on_deal_won(deal_id)` är gränssnittet mot publicering. |
| Personuppgifter | 04 kräver sparad personalliggare (2 år), "radera efter event" | Personalliggaren arkiveras spärrad separat från övrig funktionärsdata. Juridik ska kontrolleras (se nedan). |

## Fas- och beroendeordning
0. **Grund** (06): validera `06-bilaga-grundschema.sql` med `supabase db reset`, pgTAP för RLS, CI. Inget annat startar före detta.
1. **Auth + roller + adminskal i appen** (06, 05 fas 0–1): Supabase Auth, inloggning, rollmodell, audit, navigation. Flytta bort barorders PIN-inloggning.
2. **Sponsorer** (01 + 02): CRM-pipeline i appen, publika vyer, logotypflöde, hemsidan byter datakälla.
3. **Pretix** (03): webhook/kö/worker, read models, shop, truckprofiler, check-in.
4. **Funktionärer och schema** (04): tillgänglighet, schemaförslag, "Mitt schema", personalliggare.
5. **Planering och innehåll** (05): uppgifter, budget, program, innehållsblock med publicering. Bar/kök/lager flyttas in på nya schemat.
Parallellt möjligt efter fas 1: 2, 3 och 4 rör olika scheman. Fas 5 kan delas upp.

## Fördelning av kodagenter (förslag)
Varje agent får eget schema/modul, egen branch och rör inte andras migrationer. En person/agent (jag) äger `core`, auth och mergen.
- **A – Grund:** 06 uppgifter 1–15.
- **B – Sponsor:** 01 SP-00…SP-32 + 02 S-01…S-26 (schemat `sponsor`/`cms`).
- **C – Pretix:** 03 T01–T18 (schemat `ticketing`, `truck`).
- **D – Funktionärer:** 04 §15 (schemat `staff`).
- **E – Eventadmin/planering:** 05 §21 (schemat `event`, `cms`).
Regel: migrationsfiler får prefix `YYYYMMDDHHMM_<schema>_<namn>.sql` för att undvika sammanstötningar.

## Säkerhetsfynd som gäller redan idag
- barorder: anon har fullt läs/skriv på alla 15 tabeller inkl. `users` (PIN) och personalliggare. Seed-PIN i migrationerna ska betraktas som röjda. Kör aldrig barorder mot en riktig databas i nuvarande skick.
- Hemsidan: CMS-policyer `FOR ALL TO authenticated USING (true)`, ordrar läsbara för alla inloggade, ägare kan godkänna sin egen truck, mediabucket skrivbar för alla inloggade. (Öppen admin-signup är stängd i `.env.production`.)

## Beslut som kräver ägaren
1. Skapa nytt GitHub-repo `aseda-platform` för backend/migrationer (annars `supabase/` i hemsidans repo)?
2. Pretix: pretix.eu (rekommenderas första säsongen) eller self-hosted?
3. Innehåller barorders personalliggare/beställningar riktig data som måste bevaras?
4. Eventdatum 2027, målbelopp för sponsring och prislista för paket.
5. Juridik att kontrollera med revisor/Skatteverket: personalliggare (vem är näringsidkare, ideella), moms på sponsring, GDPR-gallring.
6. Var körs servern och finns backup utanför den?
Detaljerade öppna frågor finns sist i varje förslag.
