# Förslag 04: Funktionärer, tillgänglighet och schema

Status: förslag (ej beslutat). Författad 2026-12-07. Gäller appen (`../barorder`, personal.asedatruckmeet.se) som enda administration, med gemensam Supabase (schema `truckmeet`). Inget är i drift, så brytande ändringar är tillåtna.

## 0. Sammanfattning

1. **Mål:** ett sammanhängande funktionärsflöde: anmälan, profil och kompetenser, tillgänglighet, bemanningsplan, automatiskt schemaförslag, publicering, "Mitt schema", incheckning/personalliggare, kommunikation, GDPR-radering. Allt i appen, ingen separat admin på hemsidan.
2. **Nuläget är en prototyp:** `schedule_entries` (dag som text "Fredag", tider som text, `assigned_staff_ids text[]` utan FK), `schedule_people` med hårdkodade kolumner `friday_*`/`saturday_*`, `staff_ledger_entries` utan personnummer, RLS `USING (true)` för `anon` på allt, inloggning via PIN med osaltad SHA-256 i webbläsaren.
3. **Kärnbeslut 1:** Supabase Auth (e-post-OTP/magic link för funktionärer, lösenord+TOTP för admin). PIN och tabellen `users` avvecklas. Delade konton (bar, kök, skärmar) ersätts av enhetskonton med rollen `kiosk`/`display`.
4. **Kärnbeslut 2:** Person (`staff_members`) skiljs från konto (`auth.users`), så att importerade personer kan finnas innan de "tar över" sitt konto via inbjudningslänk.
5. **Kärnbeslut 3:** Efterfrågan (`shifts`, min/mål/max + kompetenskrav) och utbud (`availability_windows`) är separata datamängder; tilldelningar (`shift_assignments`) har status `proposed → published → confirmed`. Utkast syns aldrig för funktionärer (RLS).
6. **Tillgänglighet:** admin definierar tidsblock per dag; funktionären svarar "gärna / kan / nödfall / kan inte" per block (plus fri tid), anger max timmar, önskade lag, kollegaönskemål. Deadline, påminnelser och spårad ändringshistorik.
7. **Schemaförslag:** deterministisk, förklarbar optimering (hårda regler: tillgänglighet, kompetens, ålder, vilotid, överlapp; mjuka mål: rättvisa, kollegaönskemål, preferenser, stabilitet). MVP i TypeScript (girig start + lokal sökning) som delad ren funktion; senare CP-SAT. Admin justerar med dra-och-släpp; samma valideringsfunktion körs i klient och i databas-RPC.
8. **Personalliggare (Skatteverket):** append-only `attendance_events`, incheckning via roterande QR på plats-kiosk eller i appen, PIN som reserv, offline-kö, pappersreserv (SKV 605). Personnummer krävs enligt SFF 9 kap 5 § och lagras krypterat, endast för antagna. Retention för liggare är 2 år efter beskattningsårets utgång, vilket krockar med "radera efter event" och löses med separat spärrad arkivering.
9. **Funktionärens vy:** mobil först, offline-cache, ICS-prenumeration, push + e-post/SMS-reserv, påminnelse före pass, byte/återbud med godkännande, jour/ersättarlista med "först till kvarn".
10. **GDPR:** dataminimering i steg (personnummer först när man är antagen), samtycke per ändamål, allergier som känsliga uppgifter, automatisk radering/anonymisering efter retention, åtkomstlogg.
11. **Dashboards:** realtidsbemanning (täckning mot min/mål, per timme, per lag, saknad kompetens, ej bekräftade, no-show).
12. **Migrering:** `schedule_*` och `staff_ledger_entries` mappas till nya tabeller via engångsskript (avsnitt 13). Den gamla ledgern saknar personnummer och är inte jämförbar med lagkraven.
13. **MVP (fas 1-3):** auth + RLS, anmälan/import, profil/kompetens, tillgänglighet, pass/bemanningsplan, manuellt schema med konfliktvarningar, publicering, Mitt schema, incheckning/liggare. **Senare:** auto-optimering v1, byten, utskick, logistik, dashboards v2, CP-SAT.
14. **Öppna frågor till Oscar** finns i avsnitt 16 (vem är näringsidkare för personalliggare, avlönas någon, eventdatum, antal personer).

---

## 1. Utgångsläge (läst i koden)

| Område | Fil / migration | Observation |
|---|---|---|
| Pass | `20260603120000_schedule_entries.sql` | `day text`, `start_time text`, `end_time text` (sluttid <= starttid tolkas som efter midnatt i `ScheduleDisplay.tsx` `entryRange`), `required_count`, `assigned_names text[]` + `assigned_staff_ids text[]` (dubbel sanning, ingen FK), `position text` + `position_id`. |
| Positioner | `20260603123000_schedule_positions_people.sql` | `schedule_positions(name, active, sort_order)`: platt lista, ingen koppling till plats, tid, kompetens eller lag. |
| Personer | samma + `...weekend_availability.sql` | `schedule_people` med `preferred_day`, `available_start/end` och `friday_*`/`saturday_*`. Ingen koppling till konto. Tillgänglighet kan bara vara ett intervall per dag, bara fre/lör. |
| Liggare | `20260609100000_staff_ledger.sql` | `staff_ledger_entries(name, role scheduled/security/extra, day text, check_in_at, check_out_at)`. **Inget personnummer/samordningsnummer, ingen arbetsgivare, ingen arbetsplatsadress**, uppfyller alltså inte SFF 9 kap 5 §. Personalen incheckas av en operatör i `StaffLedgerDashboard.tsx` (ej självincheckning). Radering sker med klientsidig lösenordskontroll (`passwordMatches`). |
| Planering | `20260603154000_event_planning_tables.sql` | `planning_tasks` (assignee_id mot `users`), kan återanvändas för bemanningsuppgifter men hör hemma i separat förslag. |
| Auth | `src/lib/auth.ts` | `hashPassword` = SHA-256 utan salt i klienten; `passwordMatches` jämför i webbläsaren; fallback `password === user.pin`; admin får alla roller hårdkodat i `getUserRoles`. |
| RLS | alla migrationer | `FOR ... TO anon USING (true) WITH CHECK (true)` på alla tabeller, inklusive `users` (PIN-koder läsbara) och `staff_ledger_entries`. Vem som helst med anon-nyckeln kan läsa och radera personalliggaren. |
| Logik | `ScheduleDisplay.tsx` och `AdminPanel.tsx` | `availabilityForDay`, `isWithinAvailability`, `overlapsSchedule`, `scheduleConflictsFor` är kopierade i två filer. Ska bli ett delat paket. |
| Import | `AdminPanel.tsx` `parseSchedulePeopleImport` | Klistra in TSV/CSV: namn, fre start, fre slut, lör start, lör slut, notering. Bra startpunkt för kalkylarksimport, men måste generaliseras. |
| Push | `push_subscriptions`, `native_push_tokens` | Refererar `users(id)`; byts till `auth.users`. Capacitor push finns redan (`pushNotifications.ts`, `NativePushBootstrap.tsx`). |
| UI-storlek | `AdminPanel.tsx` 1588 rader, `EventPlanningDashboard.tsx` 807 | Schema-/personaladmin bör bryta ut till egen modul (`src/features/crew/`). |

## 2. Principer

1. **Auktorisering i databasen** (RLS + RPC), inte i klienten (jfr AGENTS.md).
2. **En sanning per fakta:** namn i `staff_members`, inte i passen; position som FK, inte text.
3. **Tid som `timestamptz`** i `Europe/Stockholm`-semantik; "Fredag" är en visning, inte data. Pass som går över midnatt är helt enkelt `ends_at > starts_at` på nästa kalenderdag.
4. **Förklarbarhet:** varje automatisk tilldelning sparar skälen. Varje regelbrott visas för admin med regelkod.
5. **Mjuk vs hård:** hårda regler blockerar (eller kräver loggad override om de är administrativa), mjuka ger poängavdrag och varning.
6. **Offline först** för det som måste fungera på fältet: Mitt schema och incheckning.
7. **Minimera:** samla in det som behövs, först när det behövs; radera enligt plan.
8. **Idempotent och spårbart:** klientgenererade UUID på incheckningar, `audit_log` på admin-ändringar, optimistisk låsning (`version`) i schemaredigering.

## 3. Roller och behörigheter

Roller är data (`role_assignments`), ej en `text[]` på användaren. Roll kan begränsas till event och lag.

| Roll | Kan | Kan inte |
|---|---|---|
| `staff` (alla funktionärer, implicit via `staff_members.user_id = auth.uid()`) | läsa/skriva egen profil, egna svar, egen tillgänglighet; läsa publicerat schema (namn, lag, tid) för kollegor på samma pass; begära byte/återbud; checka in sig själv | se andras kontaktuppgifter, kompetensbevis, personnummer, andras önskemål |
| `team_lead` (per lag) | se och bekräfta lagets pass, godkänna byten inom laget, se lagets funktionärers telefon, skicka utskick till laget, manuell incheckning av lagets personer | ändra andra lags schema, se personnummer |
| `staffing_admin` (bemanningsansvarig) | allt i bemanning: pass, tillgänglighet, schemaförslag, publicering, utskick, import | ändra roller, se dekrypterat personnummer |
| `ledger_operator` | se närvaro, rätta via tilläggsrad, exportera personalliggare (inkl. personnummer) vid kontrollbesök | ändra schema |
| `event_admin` | allt ovan + roller, inställningar, GDPR-radering, retention | |
| `kiosk` (enhetskonto per plats) | registrera in/ut-händelser via RPC för personer med pass på platsen; läsa dagens förväntade lista (namn, ej personnummer) | läsa övrigt |
| `display` (schemaskärm/TV) | läsa publicerad vy utan personuppgifter utöver visningsnamn | skriva |

Principer: minsta behörighet; `service_role` används bara i Edge Functions; alla `security definer`-funktioner sätter `search_path` och kontrollerar roll själva; känsliga fält (personnummer, allergier, begränsningar) ligger i **separata tabeller** med egna policies, inte som kolumner man råkar läsa med `select *`.

## 4. Användarflöden

### 4.1 Rekrytering och anmälan

```
Källa A: publik anmälan (hemsidan -> länk till appen /anmal)
Källa B: inbjudningslänk (lagansvarig delar länk med förinställt lag/roll)
Källa C: import från kalkylark (admin)
Källa D: återkommande ("Vill du vara med igen?") från förra årets alumni (kräver samtycke)

Anmälan (3 steg, < 3 min)
  1. Konto: e-post (OTP) eller mobil (SMS-OTP, valfritt)    -> auth.users + staff_members
  2. Om dig: namn, mobil, födelseår, tidigare erfarenhet
  3. Vad vill du göra: lag-önskemål (rangordnat), kompetenser (kryssrutor), kommentar
  -> status 'applied' ; bekräftelsemejl ; admin ser kö i "Anmälningar"
Admin: godkänn / avslå / väntelista / bjud in till specifikt lag  -> status 'accepted' -> funktionär får push/e-post
Efter 'accepted': funktionären ombeds komplettera (tillgänglighet, t-shirt, mat, boende, personnummer för liggare)
```

Regler: under 18 år kräver målsmans samtycke (fält + uppladdning/länk) och spärrar vissa pass (alkohol). Personnummer efterfrågas aldrig i anmälan, först när status är `accepted` och bara om personen har pass där liggare krävs (se 9).

**Inbjudningslänkar:** `https://personal.asedatruckmeet.se/i/<token>`; token lagras som hash, har `max_uses`, `expires_at`, förinställt `team_id`, `auto_accept`, `skill_hints`. Kan återkallas.

**Import från kalkylark:** admin klistrar in/laddar upp CSV/XLSX (parsning i webbläsaren). Steg: kolumnmappning (förifylld heuristik på rubriker som "namn", "e-post", "mobil", "fredag", "lördag"), förhandsgranskning med felmarkering (saknad e-post, dubblett via normaliserad e-post/mobil), dry-run, commit i en transaktion till `import_batches` + `staff_members` (utan konto) + valfritt `availability_windows`, och skicka inbjudningar i batch. Ångra-knapp per batch (raderar rader med `import_batch_id` som inte rörts).

### 4.2 Profil, roller och kompetenser

Kompetenser (`skills`) är katalogdata med flaggor:

| Kompetens | Kräver bevis | Giltighet | Används som hårt krav |
|---|---|---|---|
| Serveringsansvarig (alkohol) | ja (intyg/kunskapsprov, verifieras av admin) | per tillstånd/event | minst 1 per öppen bar enligt serveringstillstånd (verifiera exakt krav mot kommunens beslut) |
| Barpersonal 18+ | ålder (härleds från födelsedatum) | | alkoholservering |
| Truckguide | nej, godkänns av lagledare | | ja på guidepass |
| Parkering/trafik | nej | | |
| Kök/livsmedelshantering | ev. intyg (egenkontroll) | | |
| Rigg/bygg | ev. truckkort/hjul-/liftintyg | utgångsdatum | ja för liftpass |
| Ordningsvakt | ja (via säkerhetsbolag, extern arbetsgivare) | | |
| Första hjälpen/HLR | ev. intyg | utgångsdatum | önskvärt per område |

Statusar på `staff_skills`: `self_declared` (funktionär kryssar) -> `verified` (admin/lagledare markerar, ev. uppladdat intyg i privat bucket) -> `rejected`/`expired`. Schemaläggaren behandlar bara `verified` (eller `self_declared` om kompetensen är konfigurerad som "räcker själv-deklarerat") som uppfyllt hårt krav. Uppladdade intyg raderas efter verifiering (spara bara `verified_by/at/valid_until`), om inte tillståndet kräver kopia.

### 4.3 Tillgänglighet

**Modell.** Admin definierar `availability_blocks` per event (t.ex. "Fre 08-12", "Fre 12-18", "Fre 18-24", "Lör 08-12" ... 4-6 h, justerbart, kan överlappa passen eftersom passen bryts mot block vid matchning). Funktionären svarar per block:

| Nivå | Betydelse | Poäng i optimering |
|---|---|---|
| `preferred` (Gärna) | vill gärna jobba | +bonus |
| `available` (Kan) | kan jobba | neutral |
| `if_needed` (Nödfall) | bara om det behövs | straff |
| `unavailable` (Kan inte) | hård spärr | hård regel |
| (inget svar) | behandlas som `unavailable` efter deadline, annars "obesvarad" | |

För den som vill vara exakt finns **fria intervall** ("Jag kan lör 14:30-21:00") som sparas som `availability_windows` utan `block_id`. Blocksvar och fria intervall lagras i samma tabell.

**Övriga uppgifter** (en gång per event, `staff_preferences`):
- Önskemål om lag/position (rangordning 1-3), "kan vilken som helst".
- Max timmar totalt / per dag, minsta önskade antal timmar, "helst sammanhängande pass", "behöver paus efter X h".
- Begränsningar: strukturerade taggar (t.ex. `no_lifting`, `no_night`, `no_alcohol_service`), valfri fritext. Dessa är potentiellt hälsouppgifter (GDPR art. 9): frivilliga, egen samtyckesruta, syns bara för `staffing_admin`.
- Kollegaönskemål (`colleague_requests`): "jobba med" (prefer) och "undvik" (avoid, alltid mjukt, anledning syns bara för bemanningsansvarig). Sök bland befintliga funktionärer eller bjud in via e-post. Ömsesidighet ger extra poäng. "Måste vara tillsammans" (t.ex. förälder-barn, samåkning) kan bara sättas av admin som hård regel.

**Deadlines och ändringar.**
- `events.availability_deadline` styr tre lägen: *öppen* (fri redigering), *efter deadline* (redigering tillåts, markeras `late`, notis till bemanningsansvarig, optimeringen kan ha körts), *efter publicering* (ändring som berör tilldelat pass blir automatiskt en återbudsförfrågan, se 4.7; i övrigt fri).
- Varje ändring skrivs till `availability_audit` (vem, när, före/efter).
- Påminnelser (se 10): deadline minus 7 dagar, minus 2 dagar, deadlinedagen, plus ett sista "Du har inte svarat" efter deadline. Kanalordning: push, e-post, SMS (SMS endast till obesvarade, budgetstyrt).

### 4.4 Passbehov / bemanningsplan

Planeringsenheten är **pass** (`shifts`): en position på en plats under ett tidsintervall med behov.

- **Struktur:** `teams` (Bar, Kök, Parkering, Truckguide, Rigg, Säkerhet, Info) -> `staff_positions` (t.ex. "Barista", "Kassa bar 1", "Grindvakt", "Guide Truck Parade") -> `shifts` (position + `work_sites` + tid).
- **Per pass:** `min_count` (måste), `target_count` (mål), `max_count` (tak), `priority` (1-5), kompetenskrav (`shift_skill_requirements`: t.ex. minst 1 serveringsansvarig), ev. `min_experienced` (minst X personer som jobbat förut).
- **Ersättare/jour:** pass kan ha `reserve_count`; tilldelning med `role='reserve'` räknas inte mot min/mål men är första kandidat vid återbud. Dessutom finns en event-gemensam jourpool (personer som markerat "kan rycka in").
- **Passmallar:** `staffing_templates` genererar pass per dag och tidsfönster (t.ex. Bar 1 öppnar 12:00-24:00, delat i skift à 4-6 h med 30 min överlapp för överlämning). Admin kan redigera enskilda pass efteråt.
- **Rutnät för planering:** tid på X-axel, plats/position på Y-axel, behovstal i cellerna, snabbredigering (Excel-lik) och kopiera dag.
- **Koppling till barorder:** `work_sites` återanvänder `locations` (bar, lager) så att bar-/lagerflödet och schemat delar platsbegrepp.

### 4.5 Automatiskt schemaförslag

1. Admin låser planen (behov klart) och väljer "Skapa förslag". Valfritt: lås vissa tilldelningar (`locked`), välj regeluppsättning och vikter (förinställda profiler: "Rättvis", "Kompetens först", "Minimera byten").
2. Förslaget skapas som `proposed`-tilldelningar i en `schedule_runs`-körning (flera körningar kan jämföras: poäng, antal ofyllda, rättvisemått).
3. Admin ser **Bemanningskarta** (täckning per pass), **Förklaringar** och **Konflikter**, justerar med dra-och-släpp, kör om "fyll luckor" (rör inte låsta), och publicerar.
4. Algoritmen beskrivs i avsnitt 8.

### 4.6 Publicering

- "Publicera" kör en kontroll (checklista): inga hårda konflikter, alla pass uppfyller min eller är uttryckligen godkända som underbemannade, alla kompetenskrav uppfyllda, inga `proposed` kvar utan beslut.
- Publicering sätter `status='published'`, skapar `schedule_publications` (versionsnummer, ögonblicksbild som jsonb, ändringslogg "vad ändrades sedan förra versionen") och köar notiser: en sammanfattning per berörd person ("Du har 3 pass: ..."), inte en notis per pass.
- **Nypublicering efter ändringar** skickar bara notiser till de som berörs (diff mot föregående version). Funktionärerna ser "Ändrat sedan sist" i Mitt schema.
- Bekräftelse: funktionär trycker "Jag har sett/bekräftar" per pass eller för hela schemat. Obekräftade efter 24 h (konfigurerbart) -> påminnelse, sedan flaggas för lagledare.

### 4.7 Mitt schema (funktionären)

- **Mobil först**, startvyn är "Nästa pass" (vad, var, när, vem är lagledare, vilka jobbar med dig, karta/plats, vad ska jag ha med).
- **Offline:** schemat och passdetaljer cachas (IndexedDB; i Capacitor även lokal lagring). Visar "Senast uppdaterad 14:32" och en banner om cachen är gammal. Ändringar som kräver nät (byte) köas inte tyst: de visar tydligt att de inte skickats.
- **Kalenderexport:** (a) enskilt pass "Lägg till i kalender" (.ics), (b) **prenumerationslänk** `webcal://.../ics/<token>` med personlig, återkallbar token (Edge Function `truckmeet-ics` returnerar `text/calendar` med stabilt `UID` per pass, `SEQUENCE` ökar vid ändring, `VALARM` 60 min före). Token är bara läsrättighet för den personens publicerade pass.
- **Push** (befintlig web push + Capacitor): nytt/ändrat/inställt pass, påminnelse (T-24 h kvällen innan kl 19 och T-90 min före pass), bekräftelsebegäran, byte godkänt/avslaget, utskick. Reserv: e-post, och för kritiska (inställt pass inom 24 h) SMS.
- **Byta pass / återbud:** se flödet nedan.
- **Incheckning/utcheckning:** knapp aktiveras 30 min före pass; kräver att man är på plats (se 9.2).

**Byte/återbud (state machine för `swap_requests`):**

```
Typer: 'swap' (byt med viss person), 'giveaway' (lämna, vem som helst får ta), 'cancel' (återbud), 'sick' (sjukanmälan, akut)

swap:     requested -> peer_accepted -> approved | rejected   (godkännande av lagledare/auto)
giveaway: requested -> open_offer (visas för behöriga kollegor) -> claimed -> approved | rejected
cancel:   requested -> approved | rejected   (ersättare söks vid godkännande)
sick:     requested -> auto_approved -> callout (jourlista/ledig kompetent personal notifieras) -> filled | unfilled

Autogodkänn om: nya personen uppfyller alla hårda regler OCH passet startar > 48 h bort (konfigurerbart) OCH laget tillåter autogodkännande.
Annars: lagledare får godkännandeuppgift (push + lista "Att godkänna").
Missbruksskydd: tak för antal byten per person/event, krav på orsak vid <24 h, allt loggas, lagledare kan återkalla.
Original-tilldelning ligger kvar tills godkännande (ingen lucka vid väntan).
```

**Akut återbud/jour:** `callout`-RPC väljer kandidater (kompetens, ledig, ej överskrider max timmar, nära i tid, jourflagga), skickar push till topp N, **första som accepterar vinner** (RPC med `SELECT ... FOR UPDATE SKIP LOCKED` på erbjudandet). Lagledare ser status i realtid.

### 4.8 Måltider, utrustning, t-shirt, boende

Samlas i ett kompletteringsformulär efter `accepted`: t-shirtstorlek (modell + storlek), kostpreferens (vegetarisk/vegan) och **allergier/specialkost som frivilligt separat fält med samtycke** (hälsouppgift), boende (behöver/egen lösning/med vem), transportbehov (parkering/samåkning), nödkontakt (frivillig).
- **Måltider:** `meal_entitlements` genereras av pass (t.ex. 1 måltid per 4 h arbetad, max 2 per dag; konfigurerbar) -> funktionären ser "Du har matbiljett 12:30 vid Köket" och visar QR; kök skannar/bockar av. MVP: bara lista för köket (antal per måltid och kost); QR senare.
- **Utrustning:** `equipment_items` (väst, walkie, nyckel, kassalåda, t-shirt) med utdelning/återlämning mot person (`equipment_issues`) och påminnelse vid utcheckning om något ej återlämnats.
- **Boende:** `lodging_units` (rum/tält/stuga med kapacitet) och `lodging_assignments`. MVP: lista och manuell tilldelning; senare matchning med kollegaönskemål.
- **Skatt/förmåner:** gratis mat/boende/t-shirt till ideellt arbetande kan ha skattekonsekvenser; avstäm med redovisningskonsult innan beslut (se risker).

### 4.9 Kommunikation

`message_campaigns` med **målgrupp som sparat filter** (jsonb): lag, plats, pass (idag/imorgon), status (accepted/obekräftad/ej svarat tillgänglighet), kompetens, "incheckade just nu". Kanaler: push, e-post, SMS, och anslag i appen ("Meddelanden"). Mallar med variabler (`{{namn}}`, `{{nästa_pass}}`). Förhandsvisning av mottagarlista och antal innan utskick; utskick är asynkrona (outbox-tabell `notifications`) med leveransstatus per mottagare. Svar på utskick: endast "Läst/Förstått"-knapp (ingen chatt i MVP; befintlig `admin_chat_messages` är separat). Behörighet: lagledare kan bara nå sitt lag, bemanningsansvarig alla. Opt-out gäller marknadsföring men inte driftkritiska meddelanden (schema, säkerhet).

### 4.10 Tidrapport och ersättning (om relevant)

Funktionärer är normalt ideella. Därför: **ingen lönehantering i appen.** Appen producerar `timesheet` per person (från incheckningar: planerad tid, faktisk tid, avvikelse) och en CSV-export. Om någon ska ha ersättning (arvode, anställd/timanställd, ordningsvakter via bolag): exporten matas till lönesystem/fakturaunderlag. Reglera först: vem är arbetsgivare, AGI/arbetsgivaravgifter, ev. arbetstidslagens vilokrav (dygnsvila 11 h, veckovila 36 h) som vi ändå använder som standardregler. Attestering: lagledare godkänner tider (`timesheet_approvals`) efter eventet; avvikelser (glömd utcheckning) justeras med spårad rättelse.

### 4.11 Behörigheter, GDPR och radering

Se avsnitt 9.4 och 10. Kort: samtycke per ändamål, retention per datatyp, spärrad arkivering av personalliggare, radering/anonymisering med loggad körning, registerutdrag och radering på begäran via admin-RPC.

### 4.12 Dashboards för bemanningsgrad

Se skärm A1. Mått: täckning = tilldelade (published/confirmed, ej reserv) / min och / mål, per pass, timme, lag och plats; saknad kompetens; obekräftade; incheckade nu mot förväntade; sena (> 15 min) och no-show; jourpoolens storlek; återbud senaste 24 h; tillgänglighetssvar i procent (före schemaläggning). Realtid via Supabase Realtime på `shift_coverage` (se SQL) och/eller periodisk polling (30 s) som fallback; displayvyn visar bara aggregat.

---

## 5. Skärmar (text-wireframes)

### Funktionär (mobil)

**F1. Anmälan (steg 3 av 3)**
```
┌──────────────────────────────┐
│ Bli funktionär 2027   ●●○    │
│ Vad vill du hjälpa till med? │
│ 1:a val  [Bar          ▾]    │
│ 2:a val  [Parkering    ▾]    │
│ 3:e val  [Vilket som   ▾]    │
│ Jag har (kryssa):            │
│ [x] Serveringsansvarig-bevis │
│ [ ] Truckkort/liftintyg      │
│ [x] Jobbat som funktionär förr│
│ Något vi bör veta? [______]  │
│ [x] Jag godkänner behandling │
│     av mina uppgifter (länk) │
│        [ Skicka anmälan ]    │
└──────────────────────────────┘
```

**F2. Tillgänglighet (rutnät dag x block)**
```
┌──────────────────────────────┐
│ Din tillgänglighet           │
│ Svara senast 15 maj (23 dgr) │
│ Fredag 11 juli               │
│  08-12  [Gärna][Kan][Nödf][✕]│
│  12-18  [Gärna][Kan][Nödf][✕]│
│  18-24  [Gärna][Kan][Nödf][✕]│
│  + Egen tid (fri)            │
│ Lördag 12 juli  ...          │
│ Max timmar/dag [8]  totalt [16]
│ Jag vill jobba med: [+ Lägg till kollega]
│   Anna S. (gärna)            │
│ Begränsningar (valfritt) [..]│
│ ● Sparat automatiskt         │
│        [ Skicka in svar ]    │
└──────────────────────────────┘
```
Tryck-för-att-cykla på en cell är snabbare än fyra knappar; samma data. Standardval "Kan inte" för tomma celler visas som grått "Ej svarat".

**F3. Mitt schema**
```
┌──────────────────────────────┐
│ Nästa pass (om 2 t 10 min)   │
│ ┌──────────────────────────┐ │
│ │ BAR 1 · Kassa            │ │
│ │ Fre 14:00-20:00          │ │
│ │ Lagledare: Kim 070-...   │ │
│ │ [Checka in]  [Karta]     │ │
│ └──────────────────────────┘ │
│ Fredag  · Lördag · Hela      │
│  14-20 Bar 1 Kassa     ✔     │
│  Lör 10-16 Parkering N  ⏳ bekräfta
│ [Lägg i kalender] [Byt/Återbud]
│ ⚠ Ändrat sedan sist (1)      │
│ Offline · uppdaterad 14:32   │
└──────────────────────────────┘
```

**F4. Passdetalj**: tid, plats, lag, kollegor (namn), uppgifter, mat (tid/plats), utrustning att hämta, [Byt pass] [Lämna återbud] [Sjukanmäl].

**F5. Byta pass**: välj orsak, välj "byt med viss person" (lista över behöriga kollegor som är lediga) eller "lämna till alla" -> status visas som tidslinje (Skickad, Kollega svarat, Godkänd).

**F6. Incheckning**
```
┌──────────────────────────────┐
│ Checka in                    │
│  [ Skanna QR vid ingången ]  │
│  eller                       │
│  Min kod: ▓▓▓▓ (visa för kiosk)
│  eller PIN [ _ _ _ _ ]       │
│ Passet: Bar 1, 14-20         │
│ Offline? Sparas och skickas. │
└──────────────────────────────┘
```

### Admin (surfplatta/dator)

**A1. Bemanning idag/realtid**
```
Fre 11 juli · 14:12                                  [Idag][Fre][Lör]
Totalt: 71% av min · 58% av mål      Obekräftade: 14   No-show: 2
        10  11  12  13  14  15  16 ...
Bar 1   ██  ██  ▓▓  ▓▓  ░░  ██     (grön=mål, gul=under mål, röd=under min)
Kök     ██  ██  ██  ▓▓  ▓▓  ██
Parkering ▓▓ ░░ ░░ ...
⚠ Bar 2 18-21: saknar serveringsansvarig   [Hitta ersättare]
⚠ Kim S. ej incheckad (pass 14:00)         [Ring] [Ersätt]
```

**A2. Passbehov (planeringsgrid)**: rader = position/plats, kolumner = timmar (30 min), cell = min/mål; kopiera dag; mallar; badge för kompetenskrav; rätt till `Generera pass`.

**A3. Personer**: filter (lag, status, kompetens, tillgänglighetssvar), kolumner (namn, status, kompetenser, timmar tilldelade/max, svar inlämnat), bulk: bjud in, godkänn, skicka utskick, exportera. Rad -> **Personprofil** med flikarna Översikt, Kompetens, Tillgänglighet (rutnät, historik), Schema, Logistik, Anteckningar (admin-only), Logg.

**A4. Schemabyggare (dra och släpp)**
```
┌ Kandidater ───────┐ ┌ Pass: Bar 1 Fre 14-20 (min 3, mål 4, kräver 1 SA) ┐
│ Sök [______]      │ │ [Kim S.  ✔SA ] [Lisa M.] [ ledig plats ]          │
│ Filter: ledig,    │ │ ⚠ Lisa M.: överlappar Kök Fre 18-22 (HÅRD)        │
│  kompetens, lag   │ │ ⓘ Kim S.: 9 h idag (mjuk, max 8)                   │
│ ┌ Anna S. ────┐   │ └────────────────────────────────────────────────────┘
│ │ ● Gärna fre │   │  Dra person -> pass. Under dragning: gröna/röda pass
│ │ 6/16 h  SA  │   │  markeras direkt (grön=ok, gul=mjuk varning, röd=hård).
│ └─────────────┘   │  [Ångra] [Fyll luckor automatiskt] [Jämför version]
└───────────────────┘  Panel "Konflikter (3)" med regelkod, orsak, åtgärdsförslag
```
Poängsidopanel: "Varför Anna?" visar skälen (se 8.5).

**A5. Schemaförslag/körningar**: lista över körningar (tid, profil, poäng, ofyllda, rättvisa), [Kör], [Jämför], [Använd som utkast], [Publicera].

**A6. Publicera**: checklista (blockerande/varnande), diff mot förra versionen ("12 nya, 4 flyttade, 2 borttagna"), mottagarantal, [Publicera och meddela].

**A7. Utskick**: målgrupp (filter + antal), kanal, mall, förhandsvisning, schemalägg, leveransstatus.

**A8. Personalliggare**: förväntade vs incheckade per plats, manuell incheckning/rättelse (tilläggsrad), kiosklägen, **Exportera för kontrollbesök** (PDF/CSV per plats och dag), indikator "Pappersreserv aktiverad".

**A9. Logistik**: tabell t-shirtstorlekar (summering), måltider per tid och kost, utrustning, boende.

**A10. Regler och inställningar**: vilotid, max timmar, ålderskrav, vikter i optimering, deadlines, autogodkännande, påminnelsetider, retention.

**A11. GDPR**: samtycken, begäran-kö, kommande raderingar, körningslogg.

---

## 6. Datamodell (SQL, Postgres/Supabase, schema `truckmeet`)

Referensschema för migrationsagenter. Uppdelas i flera tidsstämplade migrationer (se avsnitt 15). Antagande: `truckmeet.events` skapas av eventmodellen; minimal definition ingår här. Tabellprefix `staff_*` för person, `shift_*` för pass.

```sql
create schema if not exists truckmeet;
create extension if not exists btree_gist;
create extension if not exists pgcrypto;
create extension if not exists citext;

-- 6.0 Events, lag, platser -------------------------------------------------
create table if not exists truckmeet.events (
  id uuid primary key default gen_random_uuid(),
  slug text unique not null,
  name text not null,
  starts_on date not null,
  ends_on date not null,
  availability_deadline timestamptz,
  schedule_publish_target timestamptz,
  settings jsonb not null default '{}',     -- regler: min_rest_hours, max_hours_day, ...
  created_at timestamptz not null default now()
);

create table truckmeet.teams (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references truckmeet.events on delete cascade,
  code text not null,                         -- bar, kok, parkering, guide, rigg, sakerhet, info
  name text not null,
  sort_order int not null default 0,
  unique (event_id, code)
);

create table truckmeet.work_sites (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references truckmeet.events on delete cascade,
  location_id uuid,                           -- koppling till barorders locations (efter sammanslagning)
  name text not null,
  address text,                               -- arbetsplatsadress för personalliggare
  requires_ledger boolean not null default false,  -- restaurangverksamhet/serveringsställe
  qr_secret bytea not null default gen_random_bytes(32), -- för roterande QR (läses bara av RPC)
  sort_order int not null default 0
);

create table truckmeet.staff_positions (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references truckmeet.events on delete cascade,
  team_id uuid not null references truckmeet.teams,
  name text not null,
  min_age int not null default 15,            -- t.ex. 18 vid alkoholservering
  requires_ledger boolean,                    -- null = ärv från plats
  active boolean not null default true,
  sort_order int not null default 0
);

-- 6.1 Personer, konto och identitet ---------------------------------------
create table truckmeet.staff_members (
  id uuid primary key default gen_random_uuid(),
  user_id uuid unique references auth.users on delete set null,  -- null = importerad/ännu ej kopplad
  email citext,                               -- kräver extension citext
  phone text,
  full_name text not null,
  display_name text,                          -- visas för kollegor
  birth_year int,                             -- minimal åldersuppgift
  birth_date date,                            -- sätts först vid antagning
  guardian_consent_at timestamptz,            -- under 18
  notes_admin text,                           -- endast admin (policy)
  import_batch_id uuid,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create unique index staff_members_email_uq on truckmeet.staff_members (email) where email is not null;

-- personnummer separat och krypterat; läses endast via security definer-funktion
create table truckmeet.staff_identity (
  staff_id uuid primary key references truckmeet.staff_members on delete cascade,
  id_kind text not null check (id_kind in ('personnummer','samordningsnummer','foreign')),
  id_number_enc bytea not null,              -- pgp_sym_encrypt(..., vault-nyckel) i RPC
  collected_at timestamptz not null default now(),
  key_version int not null default 1
);

-- 6.2 Roller (behörighet) --------------------------------------------------
create table truckmeet.role_assignments (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users on delete cascade,
  role text not null check (role in
    ('event_admin','staffing_admin','team_lead','ledger_operator','kiosk','display')),
  event_id uuid references truckmeet.events,   -- null = alla event
  team_id uuid references truckmeet.teams,     -- för team_lead
  site_id uuid references truckmeet.work_sites,-- för kiosk
  granted_by uuid references auth.users,
  granted_at timestamptz not null default now(),
  revoked_at timestamptz
);

-- 6.3 Deltagande, kompetens, preferenser ----------------------------------
create table truckmeet.event_staff (          -- deltagande per event
  staff_id uuid not null references truckmeet.staff_members on delete cascade,
  event_id uuid not null references truckmeet.events on delete cascade,
  status text not null default 'applied'
    check (status in ('invited','applied','accepted','waitlist','declined','withdrawn','rejected')),
  employer_id uuid,                            -- null = arrangören; annars extern (säkerhetsbolag)
  engagement text not null default 'volunteer' check (engagement in ('volunteer','employee','contractor')),
  primary_team_id uuid references truckmeet.teams,
  is_standby_pool boolean not null default false,
  experienced boolean not null default false,
  tshirt_model text, tshirt_size text,
  accommodation text check (accommodation in ('none','needs','own')),
  applied_at timestamptz, accepted_at timestamptz,
  primary key (staff_id, event_id)
);

create table truckmeet.skills (
  id uuid primary key default gen_random_uuid(),
  code text unique not null,                  -- serveringsansvarig, truckguide, ...
  name text not null,
  requires_evidence boolean not null default false,
  self_declared_counts boolean not null default false,
  expires boolean not null default false
);
create table truckmeet.staff_skills (
  staff_id uuid not null references truckmeet.staff_members on delete cascade,
  skill_id uuid not null references truckmeet.skills,
  status text not null default 'self_declared'
    check (status in ('self_declared','verified','rejected','expired')),
  valid_until date,
  verified_by uuid references auth.users, verified_at timestamptz,
  evidence_path text,                          -- privat storage, raderas efter verifiering
  primary key (staff_id, skill_id)
);

create table truckmeet.staff_preferences (    -- en rad per person och event
  staff_id uuid not null references truckmeet.staff_members on delete cascade,
  event_id uuid not null references truckmeet.events on delete cascade,
  max_hours_total numeric(5,1), max_hours_day numeric(4,1), min_hours_wanted numeric(5,1),
  prefers_long_blocks boolean not null default false,
  position_ranking uuid[] not null default '{}',
  updated_at timestamptz not null default now(),
  primary key (staff_id, event_id)
);
-- hälsonära uppgifter, frivilliga, egen tabell + samtycke
create table truckmeet.staff_limitations (
  staff_id uuid not null references truckmeet.staff_members on delete cascade,
  event_id uuid not null references truckmeet.events on delete cascade,
  tags text[] not null default '{}',          -- no_lifting, no_night, ...
  free_text text,
  diet text, allergies text,                  -- art. 9: kräver samtycke
  consent_id uuid,
  primary key (staff_id, event_id)
);

create table truckmeet.colleague_requests (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references truckmeet.events on delete cascade,
  requester_id uuid not null references truckmeet.staff_members on delete cascade,
  target_id uuid references truckmeet.staff_members on delete cascade,
  target_hint text,                            -- namn/e-post om ej registrerad än
  kind text not null check (kind in ('with','avoid','must_with')),
  reason text,                                 -- syns bara för staffing_admin
  set_by_admin boolean not null default false, -- must_with kräver admin
  check (kind <> 'must_with' or set_by_admin)
);

-- 6.4 Tillgänglighet -------------------------------------------------------
create table truckmeet.availability_blocks (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references truckmeet.events on delete cascade,
  label text not null,
  starts_at timestamptz not null, ends_at timestamptz not null,
  sort_order int not null default 0,
  check (ends_at > starts_at)
);

create table truckmeet.availability_windows (
  id uuid primary key default gen_random_uuid(),
  staff_id uuid not null references truckmeet.staff_members on delete cascade,
  event_id uuid not null references truckmeet.events on delete cascade,
  block_id uuid references truckmeet.availability_blocks on delete cascade,
  starts_at timestamptz not null, ends_at timestamptz not null,
  level text not null check (level in ('preferred','available','if_needed','unavailable')),
  source text not null default 'self' check (source in ('self','admin','import')),
  late boolean not null default false,         -- inskickad efter deadline
  note text,
  updated_at timestamptz not null default now(),
  check (ends_at > starts_at)
);
create unique index availability_one_per_block on truckmeet.availability_windows (staff_id, block_id) where block_id is not null;
create index availability_lookup on truckmeet.availability_windows (event_id, staff_id, starts_at);

create table truckmeet.availability_submissions (
  staff_id uuid not null, event_id uuid not null,
  submitted_at timestamptz, last_reminded_at timestamptz,
  primary key (staff_id, event_id)
);
create table truckmeet.availability_audit (
  id bigint generated always as identity primary key,
  staff_id uuid not null, event_id uuid not null,
  changed_by uuid, changed_at timestamptz not null default now(),
  before jsonb, after jsonb
);

-- 6.5 Pass (efterfrågan) ---------------------------------------------------
create table truckmeet.shifts (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references truckmeet.events on delete cascade,
  position_id uuid not null references truckmeet.staff_positions,
  site_id uuid not null references truckmeet.work_sites,
  starts_at timestamptz not null, ends_at timestamptz not null,
  min_count int not null default 1, target_count int not null default 1,
  max_count int, reserve_count int not null default 0,
  min_experienced int not null default 0,
  priority smallint not null default 3 check (priority between 1 and 5),
  note text,
  version int not null default 1,              -- optimistisk låsning
  active boolean not null default true,
  check (ends_at > starts_at and target_count >= min_count and (max_count is null or max_count >= target_count))
);
create index shifts_event_time on truckmeet.shifts (event_id, starts_at);

create table truckmeet.shift_skill_requirements (
  shift_id uuid not null references truckmeet.shifts on delete cascade,
  skill_id uuid not null references truckmeet.skills,
  min_count int not null default 1,
  primary key (shift_id, skill_id)
);

-- 6.6 Schemaläggning (utbud/tilldelning) -----------------------------------
create table truckmeet.schedule_runs (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references truckmeet.events on delete cascade,
  created_by uuid references auth.users, created_at timestamptz not null default now(),
  profile text not null, params jsonb not null, seed bigint not null,
  score jsonb,                                 -- {total, fairness, unfilled, soft_violations,...}
  unfilled jsonb,                              -- [{shift_id, missing, blockers:{...}}]
  status text not null default 'done'
);

create table truckmeet.shift_assignments (
  id uuid primary key default gen_random_uuid(),
  shift_id uuid not null references truckmeet.shifts on delete cascade,
  staff_id uuid not null references truckmeet.staff_members,
  role text not null default 'primary' check (role in ('primary','reserve')),
  status text not null default 'proposed'
    check (status in ('proposed','published','confirmed','declined','cancelled','no_show','completed')),
  source text not null default 'manual' check (source in ('auto','manual','swap','import','callout')),
  locked boolean not null default false,       -- optimeraren rör inte
  run_id uuid references truckmeet.schedule_runs,
  explanation jsonb,                           -- {reasons:[...], alternatives:[...]}
  during tstzrange not null,                   -- kopia av passets tid (trigger)
  confirmed_at timestamptz, published_version int,
  created_by uuid references auth.users, created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (shift_id, staff_id),
  -- samma person får inte ha två aktiva primärpass som överlappar
  exclude using gist (staff_id with =, during with &&)
    where (role = 'primary' and status in ('published','confirmed'))
);
create index assignments_staff on truckmeet.shift_assignments (staff_id, status);

create table truckmeet.schedule_publications (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references truckmeet.events on delete cascade,
  version int not null, published_by uuid references auth.users,
  published_at timestamptz not null default now(),
  snapshot jsonb not null, diff jsonb,
  unique (event_id, version)
);

create table truckmeet.swap_requests (
  id uuid primary key default gen_random_uuid(),
  assignment_id uuid not null references truckmeet.shift_assignments on delete cascade,
  requester_id uuid not null references truckmeet.staff_members,
  kind text not null check (kind in ('swap','giveaway','cancel','sick')),
  counterpart_id uuid references truckmeet.staff_members,      -- vid 'swap' / 'claimed'
  counterpart_assignment_id uuid references truckmeet.shift_assignments,
  reason text,
  status text not null default 'requested' check (status in
    ('requested','peer_accepted','open_offer','claimed','approved','rejected','expired','cancelled','filled','unfilled')),
  decided_by uuid references auth.users, decided_at timestamptz,
  created_at timestamptz not null default now(), expires_at timestamptz
);

-- 6.7 Närvaro och personalliggare (append-only) ----------------------------
create table truckmeet.employers (
  id uuid primary key default gen_random_uuid(),
  name text not null, org_no text not null,
  kind text not null check (kind in ('organizer','contractor','staffing_agency'))
);

create table truckmeet.attendance_events (
  id uuid primary key,                         -- genereras av klienten (idempotens)
  event_id uuid not null references truckmeet.events,
  staff_id uuid not null references truckmeet.staff_members,
  site_id uuid not null references truckmeet.work_sites,
  assignment_id uuid references truckmeet.shift_assignments,
  kind text not null check (kind in ('in','out')),
  occurred_at timestamptz not null,            -- tid enligt enheten (kan ha legat offline)
  received_at timestamptz not null default now(),
  clock_skew_s int,                            -- beräknas vid synk
  method text not null check (method in ('qr_site','qr_personal','pin','manual','paper_import')),
  device_id text,
  recorded_by uuid references auth.users,      -- vem som registrerade (kiosk/operatör/självservice)
  unscheduled boolean not null default false,
  correction_of uuid references truckmeet.attendance_events,
  reason text
);
create index attendance_site_time on truckmeet.attendance_events (site_id, occurred_at);
-- append-only: inga UPDATE/DELETE-policies, och trigger som nekar båda

create table truckmeet.staff_pins (           -- reservinloggning vid kiosk, per event
  staff_id uuid not null references truckmeet.staff_members on delete cascade,
  event_id uuid not null references truckmeet.events on delete cascade,
  pin_hash text not null,                      -- crypt(pin, gen_salt('bf')) 
  failed_attempts int not null default 0, locked_until timestamptz,
  primary key (staff_id, event_id)
);

-- 6.8 Logistik -------------------------------------------------------------
create table truckmeet.meal_entitlements (
  id uuid primary key default gen_random_uuid(),
  staff_id uuid not null references truckmeet.staff_members on delete cascade,
  event_id uuid not null references truckmeet.events,
  meal_at timestamptz not null, meal_kind text not null,
  served_at timestamptz
);
create table truckmeet.equipment_items (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references truckmeet.events, kind text not null, label text, qty_total int
);
create table truckmeet.equipment_issues (
  id uuid primary key default gen_random_uuid(),
  item_id uuid not null references truckmeet.equipment_items,
  staff_id uuid not null references truckmeet.staff_members,
  issued_at timestamptz not null default now(), returned_at timestamptz
);
create table truckmeet.lodging_units (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references truckmeet.events, name text not null, capacity int not null
);
create table truckmeet.lodging_assignments (
  unit_id uuid references truckmeet.lodging_units on delete cascade,
  staff_id uuid references truckmeet.staff_members on delete cascade,
  from_date date, to_date date, primary key (unit_id, staff_id)
);

-- 6.9 Kommunikation och notiser --------------------------------------------
create table truckmeet.message_campaigns (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references truckmeet.events,
  created_by uuid references auth.users, created_at timestamptz not null default now(),
  title text not null, body text not null,
  audience jsonb not null,                     -- {teams:[], status:[], skills:[], shift_window:{}, ...}
  channels text[] not null default '{push}',
  critical boolean not null default false,     -- ignorerar opt-out
  scheduled_for timestamptz, sent_at timestamptz
);
create table truckmeet.notifications (          -- outbox (all utgående)
  id uuid primary key default gen_random_uuid(),
  staff_id uuid not null references truckmeet.staff_members on delete cascade,
  campaign_id uuid references truckmeet.message_campaigns,
  kind text not null,                           -- reminder_shift, publish_summary, deadline, swap_update ...
  dedupe_key text unique,                       -- t.ex. 'rem24:'||assignment_id
  channel text not null check (channel in ('push','email','sms','inapp')),
  payload jsonb not null,
  send_after timestamptz not null default now(),
  sent_at timestamptz, status text not null default 'pending', error text, read_at timestamptz
);
create index notifications_due on truckmeet.notifications (send_after) where status = 'pending';

create table truckmeet.ics_tokens (
  staff_id uuid primary key references truckmeet.staff_members on delete cascade,
  token_hash text not null, created_at timestamptz not null default now(), revoked_at timestamptz
);

-- 6.10 Inbjudan, import, samtycke, GDPR, audit -----------------------------
create table truckmeet.invite_links (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references truckmeet.events,
  token_hash text unique not null,
  team_id uuid references truckmeet.teams, auto_accept boolean not null default false,
  max_uses int, uses int not null default 0, expires_at timestamptz,
  created_by uuid references auth.users, revoked_at timestamptz
);
create table truckmeet.import_batches (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references truckmeet.events, created_by uuid references auth.users,
  created_at timestamptz not null default now(), source_name text,
  stats jsonb, rolled_back_at timestamptz
);

create table truckmeet.consents (
  id uuid primary key default gen_random_uuid(),
  staff_id uuid not null references truckmeet.staff_members on delete cascade,
  purpose text not null check (purpose in
    ('recruitment','schedule_comms','health_data','alumni_next_year','photo','guardian')),
  policy_version text not null,
  given_at timestamptz not null default now(), withdrawn_at timestamptz
);
create table truckmeet.retention_policies (
  data_class text primary key,                  -- 'application','availability','ledger','skills_evidence','health',...
  keep_for interval not null, anchored_to text not null  -- 'event_end' | 'year_end'
);
create table truckmeet.data_requests (
  id uuid primary key default gen_random_uuid(),
  staff_id uuid references truckmeet.staff_members on delete set null,
  kind text not null check (kind in ('export','erase','rectify')),
  status text not null default 'open', handled_by uuid, created_at timestamptz default now(), done_at timestamptz
);
create table truckmeet.audit_log (
  id bigint generated always as identity primary key,
  at timestamptz not null default now(), actor uuid, action text not null,
  entity text not null, entity_id text, detail jsonb
);
```

### 6.11 Vyer för täckning och liggare

```sql
-- Täckning per pass (security_invoker så att RLS gäller anroparen)
create view truckmeet.shift_coverage with (security_invoker = true) as
select s.id as shift_id, s.event_id, s.position_id, s.site_id, s.starts_at, s.ends_at,
       s.min_count, s.target_count,
       count(a.*) filter (where a.role='primary' and a.status in ('published','confirmed')) as assigned,
       count(a.*) filter (where a.role='primary' and a.status = 'confirmed') as confirmed,
       count(a.*) filter (where a.role='reserve' and a.status in ('published','confirmed')) as reserves,
       count(ai.*) filter (where ai.kind='in') as checked_in_events
from truckmeet.shifts s
left join truckmeet.shift_assignments a on a.shift_id = s.id
left join truckmeet.attendance_events ai on ai.assignment_id = a.id
where s.active
group by s.id;
```

### 6.12 Triggers och hjälpfunktioner (kod att implementera)

- `trg_assignment_during`: sätter `during = tstzrange(shift.starts_at, shift.ends_at)` från passet; uppdateras om passets tid ändras (och varnar om publicerat).
- `trg_attendance_immutable`: `BEFORE UPDATE OR DELETE` -> `raise exception`. Rättelse = ny rad med `correction_of`.
- `trg_availability_audit`: skriver `availability_audit` och sätter `late` om efter deadline.
- `fn_validate_assignment(staff, shift, mode)`: samma regler som klientens `validateAssignment` (se 8.3). Returnerar `{hard:[], soft:[]}`. `rpc_assign_staff` anropar den och vägrar vid hård överträdelse utom för admin med `override_reason`.
- `rpc_publish_schedule(event_id)`, `rpc_request_swap(...)`, `rpc_claim_offer(offer_id)`, `rpc_check_in/out(...)`, `rpc_export_personalliggare(...)`, `rpc_erase_staff(...)`, `rpc_apply_retention(...)`.

---

## 7. RLS-principer

**Grundregler:** `alter table ... enable row level security` på alla tabeller; inga policies för `anon` utom publika inbjudningsuppslag via RPC; `authenticated` styrs av roll. Policies nedan är principer, implementeras per tabell.

```sql
create function truckmeet.my_staff_id() returns uuid language sql stable security definer
  set search_path = truckmeet, public as
  $$ select id from truckmeet.staff_members where user_id = auth.uid() $$;

create function truckmeet.has_role(_role text, _event uuid default null) returns boolean
  language sql stable security definer set search_path = truckmeet, public as $$
  select exists (select 1 from truckmeet.role_assignments r
    where r.user_id = auth.uid() and r.role = _role and r.revoked_at is null
      and (r.event_id is null or _event is null or r.event_id = _event)) $$;

create function truckmeet.is_team_lead(_team uuid) returns boolean
  language sql stable security definer set search_path = truckmeet, public as $$
  select exists (select 1 from truckmeet.role_assignments r
    where r.user_id = auth.uid() and r.role='team_lead' and r.team_id = _team and r.revoked_at is null) $$;
```

| Tabell | Funktionär (egen rad) | Kollega | Lagledare | Bemanningsansvarig/admin |
|---|---|---|---|---|
| `staff_members` | SELECT/UPDATE egen (ej `notes_admin`, via vy) | läsa `display_name` via vy `staff_public` för personer på samma pass | läsa lagets personer inkl. telefon | allt |
| `staff_identity` | ingen direkt åtkomst; skriva egen via RPC | nej | nej | nej direkt; endast `rpc_export_personalliggare` (ledger_operator/event_admin) |
| `staff_limitations`, `colleague_requests` | egen | nej | nej | `staffing_admin` läs |
| `availability_*` | CRUD egen så länge event inte låst | nej | läs lagets | allt |
| `shifts` | läs om passet har egen **publicerad** tilldelning | läs samma pass | läs lagets | allt |
| `shift_assignments` | läs egna med `status <> 'proposed'` | läs medtilldelade på samma pass (publicerade) via vy | läs/skriv lagets | allt |
| `swap_requests` | skapa/läsa egna; öppna erbjudanden via vy för behöriga | motpart läser/svarar | godkänna lagets | allt |
| `attendance_events` | INSERT egna via `rpc_check_in` | nej | läs lagets, manuell rad | `ledger_operator`: läs/insert-korrektion |
| `notifications` | läsa egna | nej | nej | läs/skapa |
| `audit_log` | nej | nej | nej | läs `event_admin`; ingen skriv från klient |

Särskilda skydd:
1. **Utkast läcker aldrig:** policy `status <> 'proposed'` för funktionärer; även Realtime-kanaler styrs av RLS, så ingen utkastdata skickas.
2. **Vyer** som exponerar kollegors data använder `security_invoker = true` eller `security definer` med uttalade kolumner; aldrig `select *` över `staff_members`.
3. **Kiosk:** kan bara anropa `rpc_check_in/out` och läsa dagens förväntade lista för sin `site_id` (namn + passtid, ej kontaktuppgifter). Kioskens JWT har `app_metadata.site_id`.
4. **Display (TV):** egen vy `public_schedule_display` utan telefonnummer; kan även drivas av en signerad, roterbar visnings-URL om TV saknar inloggning.
5. **Roller i JWT** (custom access token hook) för snabbare policy-utvärdering, men databasen kontrollerar mot `role_assignments` i känsliga RPC:er (JWT kan vara upp till 1 h gammal vid återkallad roll).
6. **MFA** (TOTP) krävs för `event_admin`, `staffing_admin`, `ledger_operator`. Kontrolleras i policy via `auth.jwt() ->> 'aal' = 'aal2'` för de mest känsliga operationerna (export liggare, radering).
7. **Test:** pgTAP-tester per policy ("funktionär A kan inte läsa funktionär B", "anon får noll rader"); CI som kör `supabase db reset` + tester. En migration utan test för RLS får inte slås ihop.
8. **Edge Functions** (`truckmeet-ics`, `truckmeet-notify-dispatch`, `truckmeet-invite-claim`, `truckmeet-import-commit`) använder `service_role` men validerar anroparens JWT och roll själva; inga hemligheter i `VITE_*`.

---

## 8. Algoritm för schemaförslag

### 8.1 Arkitektur

En **ren funktion** i ett delat paket (`src/features/crew/scheduler/`, inga beroenden på React eller Supabase):

```
solve(input: SolveInput, options: { profile, seed, timeLimitMs }) -> SolveResult
validateAssignment(state, change) -> { hard: Violation[], soft: Violation[] }   // samma regelkod som i SQL
explain(result, assignmentId) -> Explanation
```
- Körs i en **Web Worker** i admins webbläsare (MVP; ingen extern tjänst, ingen serverkostnad, enkel felsökning) eller i en Edge Function för långa körningar. Skala: några hundra personer och några hundra pass är trivialt för heuristik; CP-SAT behövs först om kraven blir tätt kopplade.
- **Deterministisk** givet `seed` (reproducerbart, jämförbart).
- Indata hämtas via en RPC `rpc_scheduler_input(event_id)` som returnerar ett konsistent ögonblick (pass, personer, kompetenser, tillgänglighet, önskemål, låsta tilldelningar, regler).

### 8.2 Regler

**Hårda (aldrig brutna av optimeraren):**

| Kod | Regel |
|---|---|
| `H_AVAIL` | personen har inget `unavailable` och passet ligger helt inom `preferred/available/if_needed`-tid (efter deadline: obesvarat = ej tillgänglig) |
| `H_OVERLAP` | inga överlappande primärpass (även DB-garanterat via exclusion constraint) |
| `H_SKILL` | passets kompetenskrav (`min_count` per kompetens) uppfylls av `verified` (eller godkända själv-deklarerade) |
| `H_AGE` | ålder >= positionens `min_age`; under 18 får inte sluta efter kl 22 (konfigurerbart) och aldrig servera alkohol |
| `H_REST` | minst X h (standard 11) mellan slut och nästa start (dygnsvila) |
| `H_MAXDAY` | max timmar per dag (standard 10) och per person (egen angiven gräns) |
| `H_MAXBLOCK` | max sammanhängande arbete utan rast (standard 5 h; rast ska rymmas) |
| `H_MAXCOUNT` | passets `max_count` |
| `H_TEAMREQ` | `must_with` (admin-satt) och kandidater utan konto/ej `accepted` utesluts |

**Mjuka (poäng):**

| Kod | Mål | Standardvikt |
|---|---|---|
| `S_COVER_MIN` | fylla `min_count` (mycket stort straff för saknad) | 1000 |
| `S_COVER_TARGET` | fylla upp till mål, viktat med passets `priority` | 100 x prio |
| `S_PREF` | `preferred` ger bonus, `if_needed` ger straff | +15 / -25 |
| `S_POSITION_RANK` | personens önskade position/lag (1:a, 2:a, 3:e val) | +20 / +10 / +5 |
| `S_FAIR` | jämna timmar relativt personens önskade omfattning (minimera varians av `tilldelat/mål`) | 30 |
| `S_COLLEAGUE_WITH` | önskad kollega på samma pass eller intilliggande pass på samma plats (ömsesidigt dubbelt) | +25 |
| `S_COLLEAGUE_AVOID` | undvik par på samma pass | -40 |
| `S_CONTIGUITY` | sammanhängande block hellre än spridda korta pass; undvik hål < 2 h | 10 |
| `S_EXPERIENCE_MIX` | minst `min_experienced` erfarna per pass; jämn spridning | 40 |
| `S_STABILITY` | vid omkörning: straffa ändringar mot publicerad version (färre överraskningar) | 50 |
| `S_NEAR_MAX` | undvik att ligga på personens maxgräns | 10 |
| `S_NEWCOMER_BUDDY` | nybörjare bredvid erfaren | 15 |

Vikter är konfigurerbara per profil ("Rättvis", "Kompetens först", "Minimera ändringar") och lagras i `schedule_runs.params`.

### 8.3 Metod (MVP, TypeScript)

```
1. Förberäkna:
   för varje pass s: kandidatmängd C(s) = personer som uppfyller alla hårda regler isolerat
   (tillgänglighet, kompetens, ålder, status accepted).
   Spara för varje (s, p) som INTE är kandidat vilken regel som uteslöt (för förklaringar).
2. Fixera: låsta tilldelningar och redan publicerade/bekräftade (om "behåll publicerat").
3. Ordna pass efter "svårighet": färre kandidater per behov först (most-constrained-first),
   sedan hög prioritet, sedan kompetenskrav.
4. Girig konstruktion:
   för varje pass i ordning:
     behov = min_count (först alla pass), därefter target_count i andra varvet
     för varje plats som ska fyllas: 
        välj bästa kandidat p ∈ C(s) som fortfarande uppfyller dynamiska hårda regler
        (överlapp, vilotid, maxtimmar givet nuvarande tilldelning)
        efter poäng = Σ viktade mjuka delmål (inkrementellt beräknade)
     kompetenskrav fylls före övriga platser (en serveringsansvarig först).
5. Lokal sökning (tid-boxad, t.ex. 3-10 s), mål = maximera total poäng:
   drag: byt två personer mellan pass, flytta person till ofyllt pass, ersätt person;
   acceptera förbättringar och med låg sannolikhet försämringar (simulated annealing),
   alla drag valideras mot hårda regler (validateAssignment).
6. Rapportera: tilldelningar + poäng + ofyllda pass med "blockers"-histogram.
7. Fyll luckor-läge: som 3-5 men låst delmängd orörd, endast ofyllda platser.
```

**Varför inte direkt CP-SAT?** Tidigt kan reglerna ändras ofta, och förklarbarhet + liten kodbas väger tyngre än bevisad optimalitet. Gränssnittet (`solve`) är detsamma, så en senare Python/OR-Tools-tjänst eller `highs-js` (WASM) kan ersätta kärnan.

**Senare (CP-SAT-formulering):** binär `x[p,s]`; summera per pass `min <= Σp x <= max`; kompetens `Σp∈skill x >= k`; överlapp via parvisa begränsningar eller intervallvariabler; vilotid via förbjudna par (s1,s2) med för kort mellanrum; objektiv = viktad summa; rättvisa via minimering av max(h_p) - min(h_p) eller kvadratavvikelse (linjäriserad).

### 8.4 Rättvisa

- Mått: `tilldelade timmar / önskade timmar` per person; rapportera min/median/max och **Jain-index** (`(Σx)² / (n·Σx²)`).
- Ingen ska få fler obekväma pass (natt, tidig morgon, parkering i regn) än andra: varje pass har `discomfort` (0-3) i `positions/shifts`, och optimeringen jämnar ut summan per person.
- Långa tomma hål mellan pass undviks (`S_CONTIGUITY`).
- Nytt/ovant folk får inte systematiskt de sämsta passen: `S_NEWCOMER_BUDDY` och poängtak för obekvämt per person.

### 8.5 Förklarbarhet

För varje tilldelning sparas `explanation`:
```json
{
  "reasons": [
    {"code":"S_PREF","text":"Angav 'Gärna' fredag 12-18","points":15},
    {"code":"S_POSITION_RANK","text":"Barens 1:a val","points":20},
    {"code":"S_COLLEAGUE_WITH","text":"Jobbar med Anna S. (önskat)","points":25},
    {"code":"S_FAIR","text":"Har 6 av 12 önskade timmar","points":18}
  ],
  "alternatives": [
    {"staff":"Lisa M.","delta":-7,"why":"Redan 10 h samma dag"},
    {"staff":"Omar K.","delta":-12,"why":"Saknar verifierad serveringsansvarig"}
  ]
}
```
För ofyllda platser: "Bar 2 Fre 18-21 saknar 1: 14 kandidater utesluts: 9 saknar tid, 3 saknar kompetens, 2 bryter vilotid. Förslag: kontakta Omar K. (kan om 'nödfall' ändras), minska behov till 2, eller flytta pass 1 h." UI visar "Varför Anna?" och "Varför är passet tomt?".

### 8.6 Dra-och-släpp och konfliktvarningar

- Under dragning beräknas `validateAssignment` för alla pass och visar grön/gul/röd realtid (klientsidigt, samma kod som optimeraren).
- Släpp: skickas till `rpc_assign_staff(shift, staff, expected_version)`. Databasen validerar igen (källa till sanning), returnerar hård/mjuk lista. **Mjuka** -> bekräftelsedialog med orsak; **hårda administrativa** (t.ex. `H_AVAIL`, `H_REST`) kan överstyras av `staffing_admin` med obligatorisk orsak (loggas i `audit_log`, markeras i schemat); **hårda lagkrav** (`H_AGE` alkohol, överlapp) går inte att överstyra.
- Konflikter när något ändras i efterhand (tillgänglighet ändrad, person återbud, passtid ändrad): bakgrundsjobb `recheck_conflicts(event)` skriver konfliktlista som visas i A4 och på dashboard.
- Optimistisk låsning (`shifts.version`) och Realtime så att två admins inte skriver över varandra.

---

## 9. Personalliggare, incheckning och rapportering

### 9.1 Rättsligt underlag (verifiera innan drift)

Källa: Skatteförfarandelagen 39 kap 11-12 §§, SFF 9 kap 5 §, SKVFS 2015:6 (ändr. 2018:6), 42 kap 8 §, 50 kap 3-4 §§. Sammanfattat:
- **Restaurangverksamhet** (restaurang, kafé, catering m.m.) omfattas. Bar/servering/kök på Truckmeet är sannolikt omfattat. Avgörande: vem som är "näringsidkare" och om verksamheten är blandad (>= 25 % restaurang i lokalen).
- **Innehåll per person och arbetspass:** namn och personnummer/samordningsnummer (eller utländskt motsvarande), tid för start och slut, registrerat "i omedelbar anslutning" till att passet börjar/slutar. Även näringsidkarens identitet (namn + personnummer/organisationsnummer). Arbetsplatsens adress behövs i praktiken för redovisningen.
- **Även oavlönade (ideella, praktikanter, släktingar) och inhyrd personal** ska föras in. Undantag finns för vissa familjemedlemmar i enskild firma/fåmansföretag.
- **Förvaring:** två år efter utgången av det kalenderår då beskattningsåret gick ut. Ska finnas tillgänglig i verksamhetslokalen vid kontrollbesök (oanmält).
- **Form:** manuell (inbunden bok med förnumrerade sidor, SKV 605) eller elektronisk; elektronisk ska logga alla händelser, tillåta granskning bakåt i tiden och rättelser enbart som tillägg.
- **Kontrollavgift:** 12 500 kr per tillfälle + 2 500 kr per person som saknas i liggaren (25 000 kr vid upprepning inom ett år). Risken är alltså direkt proportionell mot antalet funktionärer.
- **Kassaregister vs liggare:** en allmännyttig ideell förening kan vara undantagen kassaregisterkravet, men det ger **inget** undantag från personalliggare. Viktigt att inte blanda ihop.
- **Pågående lagförslag** (prop. 2025/26:282, ej antagen vid kunskapsstoppet) kan kräva elektronisk överföring till Skatteverket och arbetsgivaruppgift för person med annan arbetsgivare från 2027. Designen stödjer det (`employers`, strukturerad export).
- Detta förslag är **inte juridisk rådgivning**: bekräfta med Skatteverket/revisor, särskilt (a) näringsidkare = vilken juridisk person, (b) om delar av området (t.ex. utställningsområde utan servering) ligger utanför.

### 9.2 Incheckning (metoder)

| Metod | Beskrivning | Pro | Con |
|---|---|---|---|
| **A. Plats-QR** (primär) | Kioskenhet (surfplatta, Capacitor-appen i kioskläge) visar en **roterande QR** (signerad token för `site_id` + tidsfönster 30 s, HMAC med `qr_secret`). Funktionären skannar med sin app (inloggad) -> `rpc_check_in(site, token, client_uuid, occurred_at)`. | personlig identitet säkrad av inloggning; omöjligt att checka in på distans med skärmdump | kräver att funktionärens telefon har nät eller offlinekö (se nedan) |
| **B. Personlig QR på kiosk** | Funktionären visar sin roterande personliga QR i appen; kioskens kamera skannar. Kiosken kan vara offline (har dagens lista och verifierar signatur lokalt). | fungerar utan funktionärens nät, snabb kö-hantering | kräver kameraenhet |
| **C. PIN på kiosk** | Reserv: 6-siffrig personlig PIN (hashad, spärr efter 5 fel), valfritt namnsök. Rate-limit och att kiosken visar namn+foto-initial för bekräftelse. | enkelt för dem utan telefon | PIN kan delas; mindre robust |
| **D. Manuell av lagledare/operatör** | Rad registreras av `team_lead`/`ledger_operator` med orsak (loggas, `method='manual'`). | nödvändigt för glömda | kräver kontroll |
| **E. Pappersliggare (reserv)** | Inbunden bok (SKV 605) vid varje plats som fallback vid driftstörning; sidor fotas/scannas in i efterhand (`paper_import`) eller förs in manuellt. | uppfyller lagen vid totalt strömavbrott | efterarbete |

- **Utcheckning:** samma metod, inklusive automatisk påminnelse-push 15 min efter passets slut ("Glöm inte checka ut"). Ej utcheckade stängs av lagledare vid dagens slut med rättelse (egen rad, `correction_of`, orsak).
- **Oplanerade personer** (ordningsvakter, extra hjälp): kiosken tillåter "Ny person på plats" som skapar `unscheduled=true` med namn och id-nummer (operatör registrerar) och tilldelar `employer_id` vid extern arbetsgivare.
- **Offline:** klienten genererar `id` (UUID) och `occurred_at` från enhetens klocka, lägger i en IndexedDB-/lokal outbox, synkar vid nät, serverstämplar `received_at` och räknar `clock_skew_s`. Händelser med skevhet > 2 min flaggas för granskning. Kioskens klocka synkas mot server när den är online. Lagens krav på "i omedelbar anslutning" uppfylls av att tiden fångas vid skanning, men verifiera med Skatteverket om offlinesynk anses godtagbart; **reservrutinen är papper** (E).
- **Geografi:** valfritt (senare) geofence/BLE; QR-token roterar redan.

### 9.3 Personnummerhantering

- Samlas **först när personen är `accepted` och har pass på plats med liggarkrav**. Inmatning av funktionären själv (valideras med Luhn och datumkontroll), lagras krypterat (`staff_identity`), visas aldrig i UI utom för `ledger_operator`/`event_admin` vid export, och bara via `rpc_export_personalliggare` som loggar varje export i `audit_log`.
- Nyckel i Supabase Vault/KMS, aldrig i klient, nyckelrotation via `key_version`.
- Samordningsnummer eller utländskt nummer + födelsedatum hanteras via `id_kind`.
- Alternativ för senare: BankID-verifiering (extern tjänst, kostnad) för att undvika felinmatning.

### 9.4 Rapportexport

- `rpc_export_personalliggare(event, site, from, to)` -> kolumner: näringsidkare (namn, org.nr), arbetsplatsadress, personens namn, id-nummer, dag, in-tid, ut-tid, registreringsmetod, korrigeringar (med orsak). Format: **PDF** (utskrift för plats) och **CSV** (Excel-vänlig, `;`-separerad, UTF-8 med BOM som i befintliga `downloadCsv`). Utdrag per plats för kontrollbesök måste kunna tas fram på platsen på någon minut även offline: kioskenheten cachar dagens liggare lokalt (utan fullt personnummer: tillräckligt för att visa närvaro; fullt utdrag kräver nät eller förgenererad krypterad PDF som `ledger_operator` bär med).
- "Kontrollbesöksläge": en knapp i A8 som visar alla pågående närvaro, jämför mot förväntade pass och listar personer som arbetar men inte är incheckade (potentiell avgift 2 500 kr/person).
- **Retention:** liggardata sparas 2 år efter utgången av det kalenderår då beskattningsåret gick ut. Därefter radering. Under tiden ligger de i spärrad arkivering (separat tabell/schema `truckmeet_archive`, endast `event_admin` + export).

## 10. GDPR, samtycke och radering

**Rättslig grund per behandling:**

| Behandling | Grund | Kommentar |
|---|---|---|
| Rekrytering, schema, kommunikation | avtal/berättigat intresse (ideellt uppdrag) | informera i anmälan (integritetsinformation) |
| Personalliggare | rättslig förpliktelse (SFL) | personnummer får behandlas för detta |
| Hälsouppgifter (allergi, begränsningar) | uttryckligt samtycke (art. 9) | frivilligt, återkallbart |
| Alumnilistan / inbjudan nästa år | samtycke | separat ruta, standard avslaget |
| Foton | samtycke | utanför detta förslag |
| Minderåriga (<18) | målsmans medgivande | dokumenteras |

**Minimering (checklista):** inget personnummer i anmälan; födelseår räcker för ålderskrav tills antagning; fritext för begränsningar frivilligt; ingen lagring av intygskopior efter verifiering; inga personuppgifter på publika displayer; kollegor ser bara visningsnamn.

**Retention (standardförslag, konfigureras i `retention_policies`):**

| Data | Behåll | Därefter |
|---|---|---|
| Avslagna/ej antagna ansökningar | 30 dagar efter beslut | radera |
| Anmälan/profil för antagna | 6 månader efter eventet (för utvärdering), förlängs 24 mån bara med alumnisamtycke | radera/anonymisera |
| Tillgänglighet, önskemål, preferenser | 30 dagar efter eventet | radera (aggregerad statistik behålls anonymt) |
| Hälsouppgifter, allergier | 30 dagar efter eventet | radera |
| Schema/pass/tilldelning | 12 månader efter eventet | anonymisera (ta bort `staff_id`, behåll antal timmar per lag) |
| Närvaro (`attendance_events`) + identitet för liggare | 2 år efter utgången av beskattningsårets kalenderår | radera |
| Push-/enhetstokens | direkt vid utloggning, annars 90 dagar utan aktivitet | radera |
| Utskick/notiser | 90 dagar | radera |
| `audit_log` | 24 månader | radera |

Bokföringsmaterial (t.ex. ersättningsunderlag) styrs av bokföringslagen (7 år) och hanteras separat.

**Mekanik:**
- `rpc_apply_retention(event)` körs dagligen via `pg_cron` -> loggar radade rader per klass i `audit_log` (utan personuppgifter).
- `rpc_erase_staff(staff_id)`: radera/anonymisera allt utom data under lagstadgad retention (liggare, bokföring), visa vad som behölls och varför.
- `rpc_export_staff(staff_id)`: JSON med allt vi har om personen (registerutdrag).
- Samtycken versionshanterade; återkallelse tas i bruk omedelbart (t.ex. stoppar alumni-utskick, raderar hälsouppgifter).
- Underbiträden (Supabase, push-leverantörer, e-post/SMS) listas i integritetspolicy; personuppgiftsbiträdesavtal (DPA) och EU/EES-lagring verifieras.
- **Åtkomstlogg** för känsliga läsningar (export av liggare, läsning av hälsouppgifter).

---

## 11. Offline, notiser och påminnelser

**Offline-arkitektur (Capacitor + PWA):**
- Läsning: React Query (eller liknande) med persistens i IndexedDB/Capacitor Preferences; "stale-while-revalidate"; manuell "Uppdatera".
- Skrivning: **outbox** (lista över väntande mutationer med klient-UUID). Tillåtna offline: incheckning/utcheckning, bekräfta pass, spara utkast till tillgänglighet. Ej offline: byten, återbud (kräver server-validering).
- Konflikthantering: server avgör (idempotent insert på UUID, `on conflict do nothing`), klienten får tydlig status per rad (väntar/skickad/avvisad med skäl).
- Capacitor-bakgrund: återförsök vid appstart och vid nätbyte.

**Notiser:**
- Utgående ligger alltid i `notifications` (outbox) -> Edge Function `truckmeet-notify-dispatch` (körs varje minut via `pg_cron`/schemalagd funktion) skickar via Web Push/APNs/FCM (befintlig kod i `pushNotifications.ts` återanvänds, men tabellerna `push_subscriptions`/`native_push_tokens` får `staff_id`), e-post och SMS. Retry med backoff, `dedupe_key` hindrar dubbletter, kvittens (`read_at`).
- **Reservkedja** för kritiskt: push -> (om ej läst efter 10 min) SMS. Respektera tysta timmar för icke-kritiskt.
- iOS PWA-push är opålitlig; native Capacitor-app prioriteras, e-post/ICS är ständig reserv.

**Påminnelseschema (standard, relativt):**

| Tillfälle | Mottagare | Innehåll |
|---|---|---|
| Anmälan öppnar | alumni/inbjudna | länk |
| Tillgänglighet: D-7, D-2, D-0 | ej inlämnade | "Svara senast ..." |
| Efter deadline +1 d | ej inlämnade | sista chans / vi utgår från att du inte kan |
| Publicering | berörda | sammanfattning ("Du har 3 pass") |
| +24 h efter publicering | obekräftade | bekräfta |
| Dagen före pass kl 19:00 | alla med pass imorgon | "Imorgon 14:00 Bar 1" |
| 90 min före pass | alla | "Checka in vid ..." |
| Passstart +15 min | ej incheckade | till funktionär och lagledare |
| Passslut +15 min | ej utcheckade | "Glöm inte checka ut" |
| Återbud/jourlarm | jourpool | erbjudande |

---

## 12. MVP vs senare

| Fas | Innehåll | Klart när |
|---|---|---|
| **0 Härdning** (blockerar allt) | Supabase Auth, RLS på alla `truckmeet`-tabeller, roller, MFA admin, stäng anon-skrivning, ta bort PIN-flödet, rättighetstester | Ingen anonym läs/skriv; funktionär ser bara sitt |
| **1 MVP-kärna** | `staff_members`, anmälan + inbjudningslänk + CSV-import, profil + kompetenser, tillgänglighetsblock + deadline, passbehov (positioner/pass/min/mål), **manuellt** schema med konflikt-/tillgänglighetsvarning, publicering, Mitt schema (online + enkel cache), ICS-prenumeration | Ett helt event kan bemannas utan kalkylark |
| **2 MVP-drift** | Incheckning (plats-QR + PIN + manuell), personalliggare + export + pappersreserv-rutin, push-påminnelser, bekräfta pass, dashboard v1 (täckning), utskick till grupp | Lagkrav uppfyllda; dagen-D fungerar |
| **3 Automation** | Schemaförslag v1 (heuristik + förklaringar + fyll luckor), byten/återbud/jour med godkännande, rättvisemått | Admin kan skapa 80 % av schemat med ett klick |
| **4 Logistik/komplettering** | Måltidsbiljetter, utrustning, boende, t-shirt-summering, tidrapport (CSV), dashboard v2 (realtid no-show), offline-outbox full | |
| **5 Senare** | CP-SAT/HiGHS, BankID, geofence, samåkning, Wallet-pass med QR, intern chatt, prognoser, flerårig statistik (anonym), Swish-ersättning | |

**Medvetet utanför MVP:** lönehantering, BankID, geofence, komplex rättviseoptimering, chatt.

## 13. Migrering från barorders nuvarande tabeller

Inget är i drift, så det är en **engångsmigrering** med omkörbart skript (`supabase/migrations/*` för schema + ett Node-skript `scripts/migrate-barorder-crew.ts` för data, körs manuellt av ägaren mot rätt miljö; inga skrivande anrop körs av detta förslag).

| Källa | Mål | Regler |
|---|---|---|
| `users` (name, username, role/roles, pin, password_hash) | `auth.users` (inbjudningsmejl) + `role_assignments` | Endast verkliga personer får konto; skapa via Admin API från skriptet med `service_role`. PIN/hash kopieras **inte**. Delade konton (`bar`, `kok`, `schema`, `personalliggare`, `gastskarm`) blir enhets-/displaykonton eller utgår. Rollmappning: `admin` -> `event_admin`; `serveringsansvarig` -> kompetens + `team_lead` bar; `staff_ledger` -> `ledger_operator`; `schedule_display` -> `display`; `kitchen*`/`lager`/`barpersonal` hör till barorder-appens funktionsroller (separat modell, se andra förslag). |
| `schedule_people` | `staff_members` (utan konto, `import_batch_id`) + `event_staff(status='accepted')` | `note` -> `notes_admin`. Dubbletter på normaliserat namn flaggas för manuell sammanslagning. |
| `schedule_people.friday_*`, `saturday_*`, `preferred_day`, `available_*` | `availability_windows` (fria intervall, `level='available'`, `source='import'`) | Dag->datum via `events.starts_on`; "Fredag" = starts_on, "Lördag" = starts_on+1 (konfigureras). Sluttid <= starttid => nästa dygn. |
| `schedule_positions` | `staff_positions` | Lag härleds via namnmatchning (manuell tabell i skriptet), annars lag "Övrigt". |
| `schedule_entries` | `shifts` + `shift_assignments` | `day`+`start_time`/`end_time` -> `starts_at/ends_at` (Europe/Stockholm); `required_count` -> `min_count=target_count`; `position_id` (eller textmatch på `position`); `assigned_staff_ids` (text-UUID, mappas via gamla `schedule_people.id` -> nya `staff_members.id`); `assigned_names` utan matchande id -> skapa `staff_members` med `source='import'`. Tilldelningar blir `published` om de fanns, annars `proposed`. `active=false` -> `shifts.active=false`. |
| `staff_ledger_entries` | `attendance_events` (en `in` + en `out` per rad, `method='manual'`, `recorded_by` från `created_by`) | **Saknar personnummer**: dessa rader kan inte användas som liggare mot Skatteverket; behålls bara som historik om alls (rekommendation: arkivera som CSV utanför appen och radera enligt retention). `role='security'` -> `employer_id` extern arbetsgivare. |
| `planning_tasks.assignee_id` | uppdateras till `staff_members.id` / `auth.users.id` | utanför detta förslag men beroende |
| `push_subscriptions.user_id`, `native_push_tokens.user_id` | nytt `staff_id`/`user_id` mot `auth.users` | gamla `users(id)`-FK droppas |

Steg: (1) skapa nya tabeller/RLS, (2) kör skriptet i **torrkörning** (rapporterar antal, dubbletter, ej matchade namn, tider som går över midnatt), (3) granska rapport, (4) kör skarpt, (5) bygg om UI mot nya tabeller, (6) droppa `schedule_*`, `staff_ledger_entries`, `users`-kolumnerna `pin/password_hash` i en separat sista migration.

Kodmässigt: `ScheduleDisplay.tsx`, schemadelen av `AdminPanel.tsx` (`ScheduleTab`, rad ca 523-), och `StaffLedgerDashboard.tsx` skrivs om mot nya typer; delad logik (`availabilityForDay`, `isWithinAvailability`, `overlapsSchedule`, `scheduleConflictsFor`) ersätts av `scheduler/validateAssignment`. `parseSchedulePeopleImport` generaliseras till importguiden (kolumnmappning).

## 14. Risker och åtgärder

| # | Risk | Konsekvens | Åtgärd |
|---|---|---|---|
| 1 | Fel bedömning av personalliggarkrav (vem är näringsidkare, ideell förening, delområden) | kontrollavgift 12 500 kr + 2 500 kr/person | Bekräfta med Skatteverket/revisor före eventet; pappersreserv; kontrollbesöksläge |
| 2 | Personnummerläckage | GDPR-incident, förtroende | separat krypterad tabell, RPC-only, MFA, åtkomstlogg, minsta möjliga insamling |
| 3 | Offline-incheckning tidsmanipulerad/skev klocka | liggarens trovärdighet | serverstämpel, skevhetsflagga, kiosk-klocksynk, QR-rotation, papper som fallback |
| 4 | RLS-misstag (som dagens `USING (true)`) | data läcker | pgTAP-tester, granskning, CI-krav, `anon` får inget |
| 5 | Funktionärer svarar inte på tillgänglighet | dåligt underlag | enkel UI, påminnelsekedja inkl. SMS, admin kan fylla i åt personen, importera från kalkylark |
| 6 | Algoritmen upplevs som svart låda/orättvis | misstro, bråk | förklaringar, rättvisemått, manuell justering alltid möjlig, admin har sista ordet |
| 7 | Överkomplicering (optimerare före grunden) | försenad leverans | fas 1-2 först; optimering är bonus ovanpå fungerande manuellt schema |
| 8 | Notiser levereras inte (iOS PWA, avstängda notiser) | missade pass | native-app, e-post + ICS, bekräftelsekrav, SMS för kritiskt |
| 9 | Minderåriga på fel pass | juridiskt/arbetsmiljö | `H_AGE` ej överstyrbar för alkohol, målsmansmedgivande, kontrollera Arbetsmiljöverkets regler för unga |
| 10 | Skatt/förmåner för ideella (mat, boende, ersättning) | oväntad skatt/arbetsgivaravgift | rådgör med redovisningskonsult; håll ersättning utanför MVP |
| 11 | Felaktigt serveringsansvar | tillståndsproblem | modellera krav från kommunens tillståndsbeslut (`shift_skill_requirements`), visa tydlig varning och blockera publicering |
| 12 | Tillståndsdubbelbokning av två admins | förvirring | optimistisk låsning, Realtime, audit |
| 13 | Gemensam Supabase med hemsidan | oavsiktlig exponering | eget schema, explicita `grant`, inga publika vyer med persondata |
| 14 | Kvalitet på importerade kalkylark | dubbletter, fel | förhandsgranskning, dry-run, ångra batch |
| 15 | Swap-missbruk | kaos | tak, orsak, godkännande, logg |
| 16 | Radering krockar med bokföring/liggare | fel kvarhållning | retention per dataklass, spärrad arkivering, tydlig "behölls pga" |
| 17 | Realtime-kostnad/limit | dashboards hackar | aggregerad vy + 30 s polling som fallback |
| 18 | Beroende av en person (bemanningsansvarig) | flaskhals | flera `staffing_admin`, tydlig dokumentation, lagledare får delegera |

## 15. Prioriterad uppgiftslista för kodagenter

Regler för alla: en branch per uppgift (`crew/NN-kortnamn`), små commits, `npm run typecheck && npm run lint && npm run build` ska vara gröna, migrationer är nya tidsstämplade filer i `supabase/migrations/` (ändra aldrig applicerade), svenska UI-texter, inga secrets i `VITE_*`. Alla uppgifter rör barorder-repot om inget annat anges. Skriv pgTAP/enhetstester där det anges. Ingen skrivning mot produktion; allt mot lokal `supabase start`.

**P0 Fundament**
1. **Auth-migrering:** Supabase Auth i appen (magic link/OTP för funktionär, lösenord+TOTP admin), ersätt `src/lib/auth.ts` och `PinLogin.tsx`, sessionhantering i `store.tsx`. Accept: ingen PIN/hash i klienten; utloggning rensar cache.
2. **Kärnschema + roller:** migrationer för `events, teams, work_sites, staff_positions, staff_members, event_staff, role_assignments`, helpers `my_staff_id/has_role/is_team_lead`, custom claims-hook. Accept: `supabase db reset` rent.
3. **RLS-testsvit (pgTAP):** policyer enligt avsnitt 7 + tester "kan inte läsa annans data", "anon = 0 rader", "utkast osynliga". Accept: CI-steg som kör testerna.
4. **Stäng gamla öppna policies:** migration som droppar `anon`-policies på `schedule_*`, `staff_ledger_entries`, `users` (efter att nya flödet är på plats). Accept: anon-nyckel kan ingenting skrivbart.
5. **Delat paket `src/features/crew/domain/`:** typer, tidshantering (Europe/Stockholm), `validateAssignment` med regelkoder + enhetstester (flytta/ersätt kopierad logik från `ScheduleDisplay.tsx`/`AdminPanel.tsx`). Accept: regeltester för H_AVAIL, H_OVERLAP, H_REST, H_SKILL, H_AGE.

**P1 Rekrytering och profil**
6. **Anmälningsflöde** (publik route `/anmal` + `/i/:token`): formulär, `invite_links`, RPC för claim, bekräftelsemejl via Edge Function. 
7. **Importguide** (CSV/XLSX, kolumnmappning, dry-run, ångra batch, ersätter `parseSchedulePeopleImport`).
8. **Personer + profil (admin A3) och min profil (F-sida):** status, lag, kompetens (`skills`, `staff_skills`, verifiering), anteckningar.
9. **Samtycke och integritetsinfo:** `consents`, UI-rutor, versionering.

**P1 Tillgänglighet och bemanning**
10. **Tillgänglighetsblock + funktionärsrutnät (F2):** `availability_blocks/windows/submissions/audit`, deadline, "sparat automatiskt", late-flagga.
11. **Önskemål:** `staff_preferences`, `colleague_requests`, `staff_limitations` (+ samtycke).
12. **Passbehov (A2):** CRUD för positioner/pass, mallar, kopiera dag, kompetenskrav, min/mål/max/reserv.
13. **Manuell schemabyggare (A4):** dra-och-släpp (t.ex. dnd-kit), kandidatpanel, konfliktpanel, `rpc_assign_staff` med serverkontroll och override-orsak, exclusion constraint, optimistisk låsning.
14. **Publicering (A6) + `schedule_publications` + diff + notis-outbox.**
15. **Mitt schema (F3-F4):** mobilvy, cache offline, bekräfta pass, ändringsindikator.
16. **ICS:** Edge Function `truckmeet-ics` + prenumerationstoken + knapp "Lägg i kalender". Accept: Apple/Google-kalender prenumererar och uppdateras.

**P2 Incheckning och lag**
17. **Incheckning** (F6 + kioskläge): `attendance_events`, `rpc_check_in/out`, roterande plats-QR, PIN-reserv (`staff_pins`), manuell rad, offline-outbox, idempotens. Pgtap: append-only.
18. **Personalliggare (A8):** `staff_identity` (kryptering via Vault), personnummerinmatning, `employers`, export PDF/CSV, kontrollbesöksläge, pappersreserv-instruktion. Ersätter `StaffLedgerDashboard.tsx`.
19. **Notis-outbox + dispatch + påminnelser:** `notifications`, Edge Function `truckmeet-notify-dispatch`, pg_cron-scheman enligt avsnitt 11; koppla `pushNotifications.ts` till `staff_id`.
20. **Dashboard v1 (A1):** `shift_coverage`-vy, täckningskarta, saknad kompetens, obekräftade, incheckade nu, Realtime + polling.
21. **Utskick (A7):** målgruppsfilter, förhandsvisning, kanalval, leveransstatus.

**P3 Automation och förbättringar**
22. **Scheduler v1:** `solve()` (girig + lokal sökning), Web Worker, `schedule_runs`, förklaringar, fyll luckor, jämförelsevy (A5). Enhetstester med syntetiska datamängder (300 personer x 250 pass < 10 s) och fairness-mått.
23. **Byten/återbud/jour:** `swap_requests`, F5, godkännande, `callout` med först-till-kvarn, notiser.
24. **Logistik:** t-shirt/mat/utrustning/boende (A9) + måltidsbiljetter.
25. **Tidrapport:** `timesheet`-vy, attestering, CSV-export.
26. **GDPR-automation:** `retention_policies`, `rpc_apply_retention`, `rpc_erase_staff/export_staff`, A11.
27. **Migreringsskript** `scripts/migrate-barorder-crew.ts` med torrkörningsrapport (avsnitt 13) och slutlig drop-migration.
28. **Dashboard v2:** no-show, sena, jourpool, trender; **display-vy** (TV) utan persondata.
29. **Tillgänglighet (a11y) och språk:** kontrast, stor text för TV, tangentbord för DnD, skärmläsarstöd.
30. **Senare:** CP-SAT/HiGHS-kärna, BankID, geofence, samåkning, Wallet.

**Beroenden:** 1 -> allt; 2 -> 3,4,6-; 5 -> 13,22; 10 -> 13; 12 -> 13 -> 14 -> 15; 17 -> 18; 19 -> 14, 20 (notiser); 22 kräver 10-13.

## 16. Öppna frågor till beslut

1. **Näringsidkare och personalliggare:** vilken juridisk person bedriver restaurangverksamheten (förening, bolag)? Finns serveringstillstånd, vem är tillståndshavare? Vilka platser räknas som verksamhetslokal?
2. **Avlönad personal:** får någon lön/arvode (ordningsvakter, kökschef, timanställda)? Då behövs arbetsgivarstruktur, AGI och ev. kollektivavtal.
3. **Eventdatum, antal funktionärer och passmönster** (för att dimensionera deadlines, kiosker, SMS-budget).
4. **Minimiålder** per roll (15/16/18) och policy för minderåriga.
5. **SMS-budget** och e-postavsändare (domän, SPF/DKIM) för utskick.
6. **Kioskhårdvara:** surfplattor per plats, nät vid platserna (Wi-Fi/4G), strömförsörjning.
7. **Hur länge** ska alumnilista sparas (förslag 24 månader med samtycke)?
8. **Vem godkänner byten** (lagledare vs bemanningsansvarig) och autogodkännandegränser.
9. **Ersättning i natura** (mat/boende/t-shirt): skatterådgivning.
10. **Samarbete med Pretix/hemsidan:** ska funktionärer få biljett/armband automatiskt vid `accepted`? (egen integrationsuppgift)

## 17. Källor och verifiering

- Kod (läst): `barorder/supabase/migrations/20260603120000_schedule_entries.sql`, `...123000_schedule_positions_people.sql`, `...131500_schedule_people_weekend_availability.sql`, `20260609100000_staff_ledger.sql`, `20260603154000_event_planning_tables.sql`, `20260603100000_username_password_roles.sql`, `20260528110000_push_subscriptions.sql`; `src/lib/auth.ts`, `src/lib/supabase.ts`, `src/components/ScheduleDisplay.tsx`, `StaffLedgerDashboard.tsx`, `AdminPanel.tsx` (ScheduleTab), `StaffDashboard.tsx`; `Asedatruckmeet/AGENTS.md`.
- Regelverk (sammanfattat via projektets kompetensreferens, senast verifierad av den 2026-09-17; **kontrollera mot skatteverket.se innan beslut**): SFL (2011:1244) 39 kap 11-12 §§, 42 kap 8 §, 50 kap 3-4 §§; SFF 9 kap 5 §; SKVFS 2015:6 (ändr. 2018:6); prop. 2025/26:282 (förslag).
- Detta dokument är ett designförslag. Inga ändringar har gjorts i kod, databas eller externa tjänster.
