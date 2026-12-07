# Förslag 05: Eventadmin, planering och hemsidans innehåll

Status: förslag för beslut. Författare: produkt/UX-arkitekt. Datum: 2026-12-07.
Relaterade förslag (skrivs parallellt, refereras bara här): **Sponsorer**, **Pretix/biljetter**, **Funktionärer/bemanning/personalliggare**.

---

## 0. Sammanfattning

1. Appen (`barorder`, personal.asedatruckmeet.se) blir **enda administrationen** för evenemanget och hemsidan. Hemsidan blir en ren läsyta mot publicerad data. En gemensam Supabase, schema `truckmeet`.
2. Admin delas i två lägen i samma skal: **Drift** (eventdagen: bar, kök, lager, personalliggare, som idag) och **Admin** (planering, program, webb, ekonomi). Roller styr vad man ser.
3. Allt är **event-scopat** (`event_id` överallt). Nytt event skapas genom **"Kopiera förra året"** (uppgifter, budget, tillståndslista, layout, innehåll som utkast). Gamla event arkiveras skrivskyddat.
4. **RBAC** är finmaskigt: permissioner `modul.åtgärd`, roller är buntar, tilldelning per användare med scope (alla event / ett event / ett team) och utgångsdatum. Kontrolleras i databasen via `has_perm()` i RLS. MFA krävs för publicera, budget och rollhantering.
5. **Planering**: uppgifter med ansvarig, deadline, beroenden, teams; tidslinje/Gantt; milstolpar; checklistor; riskregister; budget (planerat, åtagande, fakturerat, betalt, prognos); resurslista (inköp/hyra/lån); leverantörer; tillstånd med ledtider; områdeskarta, ytor, el/vatten.
6. **Program**: scenschema med databasgaranterad krockfrihet per scen, bokningar, tekniska riders som kravlista, konfliktvy.
7. **Webbinnehåll**: block-baserade sidor, nyheter, FAQ, galleri, menyer, sv/en per språk med eget flöde, **utkast → granskning → publicering**, schemalagd publicering, förhandsvisning via token, oföränderliga versioner med återställning, SEO-fält. Publicerat innehåll ligger i en separat ögonblicksbild (`content_published`) som är det enda anon kan läsa.
8. Tvärgående: kommentarer, @omnämnanden, notiser (push/e-post/digest), **audit log** (append-only, trigger-baserad), global sök/kommandopalett (Cmd+K), mjuk radering med papperskorg, ångra.
9. **Dashboards** med KPI:er (biljetter mot förra årets kurva vid samma antal dagar kvar, bemanning, sponsorer mot mål, budget, försenade uppgifter, risker) och export (CSV/XLSX/PDF, körschema, eventbok).
10. Kvalitet inbyggd: validering i både zod och databas, WCAG 2.2 AA som acceptanskrav, publiceringsspärrar (alt-text, trasiga länkar), prestandabudget per route.
11. **Största bristerna idag** (verifierade i koden): alla inloggade kan skriva allt (`USING (true)`), `VITE_ALLOW_ADMIN_SIGNUP` gör alla till admin, appen har egen PIN-inloggning med osaltad SHA-256 i klienten, planering saknar `event_id`. Fas 0 måste åtgärda detta innan något nytt byggs.
12. MVP (Fas 1) för nästa event: auth + RBAC + audit, event/kopiering, uppgifter + enkel tidslinje, budget, block-innehåll med publicering och versioner, media, kommentarer/notiser, sök, dashboard. Program, karta, tillstånd, risker, flerspråk, Gantt och rapporter kommer i Fas 2-3.
13. Uppgiftslista för kodagenter finns i avsnitt 21 (ca 40 uppgifter, prioriterade, med beroenden).

---

## 1. Utgångsläge (vad koden faktiskt visar)

| Fynd | Källa | Konsekvens |
|---|---|---|
| Alla CMS-tabeller har policyn `FOR ALL TO authenticated USING (true) WITH CHECK (true)` | `supabase/migrations/20260817000001/2_*.sql` | Vilken inloggad användare som helst (inkl. en publik kontoinnehavare) kan ändra allt. Roller i `admin_users` (8 st) tvingas inte av databasen. |
| `isAdmin` blir `true` för alla om `VITE_ALLOW_ADMIN_SIGNUP=true` | `src/lib/auth.tsx` | Rent UI-skydd, och flaggan är på i produktionsmiljö enligt AGENTS.md. |
| `events.year` unik, en `is_active`, hero/statistik som kolumner på `events` | migration 000001 | Statistik (`stat_*_value`) är handskriven; ska härledas. Hero hör hemma i innehåll. |
| Nyheter/FAQ/galleri är typade tabeller med `is_published` boolean | migration 000002 | Ingen versionshistorik, ingen granskning, ingen schemaläggning, inget flerspråk. |
| Admin är 10 sidor (3 400 rader) i Bolt-stil, en flik per tabell | `src/pages/Admin*.tsx` | Fungerar som CRUD, inte som eventsystem. Flyttas och ersätts. |
| barorder: egen PIN/lösenord i `users`, osaltad SHA-256, jämförs i klienten; anon-policyer på schedule/planning | AGENTS.md, `20260603*` | Måste ersättas med Supabase Auth + RLS. |
| `planning_tasks` har titel/status/assignee/due/prioritet/taggar/checklist(jsonb)/bilagor(jsonb), ingen `event_id`, inga beroenden, ingen budget | `20260603154000_event_planning_tables.sql`, `EventPlanningDashboard.tsx` | Bra UX-idéer att behålla (kolumner Att göra / Arbete pågår / Slutfört / Extern utförare, sortering förfallodag+prio). Datamodellen bygger om. |
| `schedule_entries` har `day text`, `assigned_names text[]`, tider som text | `20260603120000_schedule_entries.sql` | Ska ersättas av relationsmodell (funktionärsförslaget äger detta). |
| `AdminPanel.tsx` (1 588 rader) med flikar stats/chat/users/schedule/ledger/locations/products | `barorder/src/components` | Splittras i feature-moduler. Chatten ersätts av kommentarer + notiser; `admin_chat_messages` kan arkiveras. |
| Två React-versioner (webb 19, app 18) och två migrationsmappar mot samma Supabase | båda repon | Se beslut D1 och risk R9. |

---

## 2. Principer och beslut

**Principer**
1. **Databasen avgör behörighet.** UI döljer, RLS vägrar.
2. **Event först.** Varje rad hör till ett event (eller är uttryckligen global, t.ex. leverantörer, artister, blockmallar).
3. **Aldrig skriva över historik.** Innehållsversioner är oföränderliga; övrigt loggas i audit log; radering är mjuk.
4. **Publicerat är en kopia.** Webben läser bara `content_published` och publika vyer. Utkast kan inte läcka eftersom de inte är åtkomliga för `anon`.
5. **Länka, kopiera inte.** Sponsorer, program, trucklistor och biljettstatistik visas på sajten som **databundna block** (referens), inte inklistrad text.
6. **Svenska i UI, engelska i kod/schema.** Datum `sv-SE`, vecka 24-format, kronor i öre (bigint).
7. **Mobil är ett komplement.** Desktop är primärt för redigering; mobil är optimerad för att *göra* (checklistor, uppgifter, godkänna, kommentera, söka, eventdagsläge).
8. **Bygg tunt först.** Varje modul börjar som lista + detaljpanel + kommentarer + historik. Specialvyer (Gantt, karta) läggs på när datan finns.

**Beslut att fatta (rekommendation i kursiv)**
- **D1. Vem äger migrationer?** *Admin-appens repo äger hela schemat `truckmeet` från och med Fas 0; webbrepot blir konsument med genererade typer (`supabase gen types`).* Annars krockar två append-only-mappar mot samma databas. Eftersom inget är i drift kan befintliga migrationer sammanfogas till en ren baslinje.
- **D2. Block lagras som JSON i versionen**, inte som rader per block. *Motivering:* atomär versionering/publicering/ångra, enkel diff, enkel kopiering mellan år. Delade block (t.ex. sidfot-CTA) är undantaget (tabell `shared_blocks`, refereras med id).
- **D3. SEO för en statisk SPA.** Dagens sajt är en klientrenderad SPA. *Rekommendation:* publicering triggar ett byggjobb (GitHub Actions `repository_dispatch`) som förrenderar publika sidor till statisk HTML (t.ex. `vite-react-ssg` eller liknande), med SPA-hydrering. Fallback tills dess: meta-taggar via edge function för delningsbilder (OG).
- **D4. Ett skal, två lägen** (Drift/Admin) i appen. Personal med bara driftroller ser aldrig Admin-menyn.
- **D5. Flerspråk:** sv och en från start i datamodellen (`locale` per sida), men engelska är *valfritt* per sida i MVP.
- **D6. Ingen egen bokföring.** Budgeten är ett planeringsverktyg med utfall per post; underlag exporteras som CSV till föreningens bokföringssystem. Inga personnummer eller bankkontonummer lagras.
- **D7. Realtid sparsamt:** Supabase Realtime endast för presence (vem redigerar), notiser och eventdagsvyer. Övrigt är query + invalidering.
- **D8. Bibliotek:** Radix UI (a11y-primitiver) + Tailwind, TanStack Query/Table/Virtual, react-hook-form + zod, dnd-kit, date-fns (sv), Tiptap (rik text i block), MapLibre (karta). Egen lättviktig Gantt (SVG) hellre än tungt kommersiellt paket.

---

## 3. Modulkarta

| # | Modul | Innehåll | Läge | Fas |
|---|---|---|---|---|
| A | **Plattform** | Auth, profiler, roller/permissioner, team, event, kopiering, arkiv, audit, notiser, kommentarer, sök, mediabibliotek, inställningar | Admin | 0-1 |
| B | **Planering** | Uppgifter, teams, tidslinje/Gantt, milstolpar, checklistor, riskregister, möten/beslut (enkel logg) | Admin | 1-2 |
| C | **Ekonomi** | Budget, åtaganden, utfall, intäkter, godkännanderegler, prognos | Admin | 1 |
| D | **Resurser & leverantörer** | Resurslista (inköp/hyra/lån/eget), leverantörer/organisationer, kontakter, leveranser | Admin/Drift | 1-2 |
| E | **Plats & logistik** | Områdeskarta, ytor/zoner, objekt, el/vatten/avlopp, in-/utlastning, transport | Admin/Drift | 2 |
| F | **Tillstånd & myndigheter** | Tillståndskatalog med ledtider, ansökningar, beslut/villkor, myndighetskontakter | Admin | 2 |
| G | **Program & artister** | Scener, bokningar, scenschema, riders, konflikter, körschema | Admin/Drift | 2 |
| H | **Webb** | Sidor, nyheter, FAQ, galleri, menyer, omdirigeringar, SEO, publiceringskö, förhandsvisning | Admin | 1 (bas), 2 (en/schemaläggning) |
| I | **Rapporter & KPI** | Dashboards, sparade rapporter, export, eventbok | Admin | 1 (dashboard), 3 (rapporter) |
| J | **Sponsorer** (eget förslag) | Avtal, leveranser, mål, logotyper | Admin | se förslag |
| K | **Biljetter/Pretix** (eget förslag) | Orderläsmodell, försäljning, incheckning | Admin | se förslag |
| L | **Funktionärer/bemanning/personalliggare** (eget förslag) | Pass, anmälan, schema, liggare | Drift/Admin | se förslag |
| M | **Drift** (befintligt) | Bar, lager, kök, påfyllnad, personalliggare | Drift | befintligt |
| N | **Truckar/utställare & Publikens val** | Profiler, moderering, röstning, märken | Admin | senare |

```
                       ┌────────────┐
                       │  A Plattform│  (roller, event, audit, sök, media)
                       └─────┬──────┘
        ┌───────────┬────────┼─────────┬────────────┐
   ┌────▼───┐  ┌────▼───┐ ┌──▼───┐ ┌───▼────┐  ┌────▼────┐
   │B Plan. │◄─┤C Ekon. │ │H Webb│ │G Progr.│  │ J/K/L   │
   └─┬──┬───┘  └──▲──▲──┘ └──▲───┘ └───┬────┘  │Spons/Pre│
     │  │         │  │       │         │       │tix/Funkt│
     │  └─►D Resurser────────┤         │       └──┬──────┘
     │        │   │          │         │          │
     │   ┌────▼───▼─┐   ┌────┴─────────▼──────────▼─────┐
     └──►│E Plats   │   │ I Dashboards (läser alla)      │
         │F Tillst. │   └────────────────────────────────┘
         └──────────┘
Pilar = länkar via entity_links / FK: uppgift↔tillstånd/leverantör/bokning/zon,
bokning→budgetpost, resurs→budgetpost, zon (publik)→publik karta, program (publik)→webb-block.
```

---

## 4. Informationsarkitektur och navigation

### 4.1 Skal (desktop)

```
┌───────────────────────────────────────────────────────────────────────────┐
│ ▣ Åseda Truckmeet  [Event: 2027 ▾]   🔍 Sök eller kör kommando… ⌘K   ＋ Skapa ▾  🔔3  ?  AA │
├──────────────┬────────────────────────────────────────────────────────────┤
│ ● Idag       │  Brödsmula: Planering › Uppgifter                          │
│              │  ─────────────────────────────────────────────────────────│
│ PLANERING    │   Sidtitel                         [Vyer ▾] [Filter] [+ Ny] │
│  Uppgifter   │                                                            │
│  Tidslinje   │   Huvudyta (tabell/board/tidslinje)        │ Detaljpanel   │
│  Milstolpar  │                                            │ (drawer 480px)│
│  Risker      │                                            │ Kommentarer   │
│  Checklistor │                                            │ Historik      │
│ EKONOMI      │                                            │               │
│  Budget      │                                            │               │
│  Resurser    │                                            │               │
│ PLATS        │                                            │               │
│  Karta       │                                            │               │
│  El & vatten │                                            │               │
│  Tillstånd   │                                            │               │
│ PROGRAM      │                                            │               │
│  Scenschema  │                                            │               │
│  Artister    │                                            │               │
│ FOLK         │                                            │               │
│  Funktionärer│  (länk till förslag L)                     │               │
│  Sponsorer   │  (länk till förslag J)                     │               │
│  Biljetter   │  (länk till förslag K)                     │               │
│  Truckar     │                                            │               │
│ WEBB         │                                            │               │
│  Sidor       │                                            │               │
│  Nyheter     │                                            │               │
│  FAQ         │                                            │               │
│  Galleri     │                                            │               │
│  Menyer      │                                            │               │
│  Media       │                                            │               │
│  Publicering │                                            │               │
│ RAPPORTER    │                                            │               │
│ INSTÄLLNINGAR│  Event, Team, Roller, Integrationer, Audit │               │
│ ── DRIFT ──  │  Bar, Lager, Kök, Personalliggare (befintligt)             │
└──────────────┴────────────────────────────────────────────────────────────┘
```

Regler:
- **Sidomenyn visar bara moduler där användaren har `*.read`.** Tomma grupper döljs. Grupper kan fällas ihop; läget sparas per användare.
- **Event-väljaren** i topbaren byter `event_id` i hela appen (lagras i URL: `/e/2027/...`). Aktuellt event visas som standard; äldre event visas med banderoll "Arkiv, skrivskyddat".
- **"+ Skapa"** är en global snabbmeny: Uppgift, Nyhet, Sida, Kostnad, Risk, Bokning, Kommentar/anteckning. Respekterar behörighet.
- **Detaljpanel (drawer)** är standardmönstret: klick på rad öppnar panel till höger utan att lämna listan; "Öppna i helsida" för djuplänk. Alla poster har en stabil URL.
- **Kommandopalett (Cmd/Ctrl+K)**: söker i alla entiteter (filtrerat på behörighet) och kör kommandon ("Ny uppgift…", "Gå till budget", "Byt event till 2026", "Visa mina försenade").
- **Tangentbord:** `g` sedan `u` (uppgifter), `n` ny, `/` fokus sök, `?` genvägslista. Alla genvägar kan stängas av (WCAG 2.1.4).

### 4.2 URL-struktur
```
/e/:year/idag
/e/:year/planering/uppgifter[/:id]       /tidslinje   /milstolpar   /risker   /checklistor
/e/:year/ekonomi/budget[/:lineId]        /resurser    /leverantorer
/e/:year/plats/karta   /el-vatten   /tillstand
/e/:year/program/schema   /artister[/:id]   /korschema
/e/:year/webb/sidor[/:id/:locale]   /nyheter   /faq   /galleri   /menyer   /publicering
/e/:year/rapporter
/installningar/(event|team|roller|integrationer|audit|spraklista)
/media            (global bibliotek, filtrerbart per event)
/drift/...        (befintliga driftvyer)
```
Varje route är code-splittad (lazy). Event utanför URL (t.ex. `/media`, `/installningar/roller`) använder "senast valt event".

### 4.3 Mobil

Bottenflikar (max 5): **Idag · Uppgifter · Sök · Notiser · Mer**.
- *Idag*: mina uppgifter, dagens checklistor, nästa program, senaste kommentarer. På eventdagen (event.status = `live`) byts till **Eventläge**: stora knappar, checklistor per team, "Problem" (skapar uppgift med prio hög + notis till teamledare), nästa punkt i körschemat.
- *Mer*: resten av menyn som lista; tunga redigerare (blockeditor, Gantt, karta) visas skrivskyddat med "Öppna på dator", förutom kartan som är bra på mobil för att *se* var man är.
- Åtgärder på mobil: bocka checklista, ändra status, kommentera, godkänna/avslå publicering, lägga kvitto (kamera → bilaga), ringa kontakt.
- Offline (Fas 3): checklistor och kommentarer köas lokalt (Capacitor + IndexedDB) och synkas; konflikter löses sist-vinner per fält med synlig markering.

---

## 5. Roller och behörigheter (RBAC)

### 5.1 Modell

- **Permission** = `modul.åtgärd` (t.ex. `tasks.write`). Katalog i tabellen `permissions` (seedas av migration; ändras bara via migration).
- **Roll** = namngiven bunt av permissioner (`roles`, `role_permissions`). Systemroller är oföränderliga; egna roller kan skapas av `roles.admin`.
- **Tilldelning** (`member_roles`): användare × roll × **scope**:
  - `event_id` NULL = alla event, annars ett specifikt event (så en volontär kan få åtkomst bara för 2027).
  - `team_id` NULL = hela eventet, annars bara ett team (Bar, Kök, Säkerhet, Produktion, Sponsor, Kommunikation, Ekonomi, Program).
  - `expires_at` för tillfälliga roller (extern leverantör, praktikant, eventdagens teamledare).
- **Additivt**: ingen explicit "deny". Den som behöver mindre får en mindre roll.
- **Känsliga permissioner** (`sensitive`, `requires_mfa`): `budget.*`, `content.publish`, `roles.admin`, `audit.read`, `people.read_pii`, `export.*`. Kräver MFA (AAL2) i RLS.
- **Egen-post-regel**: den som är ansvarig för en uppgift får ändra *status, kommentera och bocka checklista* även utan `tasks.write` (görs via RPC `set_task_status`, eftersom RLS inte kan begränsa kolumner).
- **Fyra ögon**: författaren kan inte godkänna sin egen version om inte `content.self_approve` finns (endast Ägare). Utgifter över ett belopp (`approval_rules`) kräver `budget.approve`.

### 5.2 Permissionkatalog (urval)

| Modul | Permissioner |
|---|---|
| events | `events.read`, `events.write`, `events.create`, `events.copy`, `events.archive`, `events.set_public_active` |
| tasks | `tasks.read`, `tasks.write`, `tasks.assign`, `tasks.delete`, `milestones.write`, `checklists.write`, `risks.read`, `risks.write` |
| budget | `budget.read`, `budget.write`, `budget.entries.write`, `budget.approve`, `budget.baseline` |
| resources | `resources.read`, `resources.write`, `vendors.read`, `vendors.write`, `vendors.read_contacts` |
| site | `site.read`, `site.write`, `utilities.write`, `permits.read`, `permits.write` |
| program | `program.read`, `program.write`, `bookings.read`, `bookings.write`, `bookings.read_fees`, `riders.review` |
| content | `content.read`, `content.edit`, `content.submit`, `content.review`, `content.publish`, `content.self_approve`, `content.delete`, `media.read`, `media.upload`, `media.delete` |
| collab | `comments.write`, `comments.moderate`, `audit.read`, `reports.read`, `reports.export`, `search.all` |
| people | `people.read`, `people.read_pii`, `members.invite`, `roles.admin` |
| extern | `sponsors.*`, `tickets.*`, `staff.*` (definieras i respektive förslag; samma `has_perm`) |

### 5.3 Systemroller (rekommenderade, L=läs, S=skriv, G=godkänn/publicera, A=admin)

| Roll | Plan | Ekon. | Resurser | Plats/Till. | Program | Webb | Media | Folk/PII | Roller/Audit |
|---|---|---|---|---|---|---|---|---|---|
| **Ägare** (super) | A | A | A | A | A | A | A | A | A |
| **Eventansvarig** | S | L+G | S | S | S | G | S | L | L (audit) |
| **Produktionsledare** | S | L | S | S | S | L | L | L | - |
| **Ekonomiansvarig** | L | A | L | L | L (arvoden) | - | - | - | L (audit) |
| **Programansvarig** | L | L (egna poster) | L | L | S | L | S | L | - |
| **Sponsoransvarig** | L | L (intäkter) | - | - | - | S (sponsorsidor) | S | - | - |
| **Redaktör** | L | - | - | - | L | S (skicka in) | S | - | - |
| **Granskare/Publicerare** | - | - | - | - | - | G | S | - | - |
| **Teamledare** (scope team) | S (teamets) | L (teamets) | S (teamets) | L | L | L | L | L | - |
| **Funktionär** (driftroll) | L (egna) | - | - | - | L | - | - | - | - |
| **Extern** (tidsbegränsad, t.ex. leverantör/artistbokare) | L (tilldelade) | - | L (tilldelade) | L (zon) | L (egen bokning) | - | - | - | - |
| **Revisor/Läsare** | L | L | L | L | L | L | L | - | L (audit) |

### 5.4 Admin-UI för roller
Se vy 9. Principer: matris roll × modul i klartext ("Kan läsa / Kan ändra / Kan godkänna"), "Visa som" (impersonation i läsläge, loggas), "Vem har åtkomst till X?" (omvänd uppslagning), utgångsdatum syns som chip, inbjudan via e-postlänk, avaktivering utan radering. Ändringar av roller loggas som `permission_change` i audit log och triggar notis till Ägare.

### 5.5 Inloggning för personal på eventdagen
PIN-flödet försvinner ur klienten. Rekommendation (detaljer i funktionärsförslaget): Supabase Auth med e-post-/SMS-engångskod eller magisk länk, plus en kioskinloggning via kortlivad QR/kod som utfärdas av teamledare. PIN får aldrig vara en hash som jämförs i webbläsaren.

---

## 6. Flera event och år

### 6.1 Livscykel
`planning → announced → tickets_on_sale → event_week → live → finished → archived`
- `events.is_public_active` är unik (partiellt unikt index): exakt ett event styr startsidan.
- Statusbyte är en åtgärd med förhandsgranskning ("Detta publicerar nedräkningen och aktiverar biljettknappen") och kräver `events.write`.
- `archived` => allt event-scopat är **skrivskyddat** (RLS-funktion `event_is_open(event_id)`), utom kommentarer och retrospektiv.

### 6.2 Kopiera förra årets event (guide)

Steg i en guide på `/installningar/event/kopiera`:
1. **Källa** (default senaste) och **nytt år**, startdatum. Guiden räknar `skift = nytt_start - gammalt_start` och flyttar datum. Uppgiftsdeadlines kopieras *relativt eventstart* (`due_rel_days`) och blir vanliga datum i kopian.
2. **Välj vad som kopieras** (alla förbockade utom där annat anges), med antal per sort:
   - Team och rollpresets (ja)
   - Uppgifter + checklistor + beroenden + milstolpar (ja; status återställs till `todo`, ansvariga behålls om användaren fortfarande är aktiv, annars tomma)
   - Budgetkategorier och -poster (ja; belopp kopieras med valfri uppräkning i % per kategori; utfall kopieras aldrig)
   - Resurslista (ja; antal behålls, status återställs)
   - Tillståndslista med ledtider (ja; nya förfallodatum, status `todo`)
   - Risker (ja; status "granska", poäng behålls)
   - Zoner, objekt, el/vatten-punkter, karta (ja)
   - Webbsidor (ja, **som utkast**, aldrig publicerade; datum i text flaggas av en "datumvarning" som listar siffror som liknar gamla år/datum)
   - Scener (ja), bokningar och scenschema (**nej**), nyheter (nej), galleri (nej, arkiveras istället), sponsoravtal/biljetter/bemanning (enligt respektive förslag; default nej)
3. **Förhandsvisning (dry run)**: tabell med antal poster per typ + varningar ("14 uppgifter har ansvarig som inte längre har åtkomst", "3 tillstånd får ledtid som redan passerat").
4. **Kör** (edge function/RPC `copy_event` i en transaktion, id-mappning via temporär tabell, loggas i `event_copy_runs` och audit log). Resultat: ny event-rad i status `planning`, banderoll "Kopierat från 2026".
5. **Efteråt: Retrospektiv.** Före kopiering föreslår guiden att gå igenom förra årets `retro_items` ("Vad gick fel/bra, gör annorlunda"). Punkter märkta "gör annorlunda" blir uppgifter i nya eventet.

### 6.3 Mall
Ett event kan markeras som **mall** (`is_template`) för ett helt nytt koncept (t.ex. vinterträff). Samma kopieringsflöde.

### 6.4 Arkiv
- Arkivvy: kort per år med nyckeltal (besökare, biljetter, budget utfall mot plan, antal funktionärer, sponsorintäkt, bildantal) från `kpi_snapshots` (fryses vid arkivering).
- Allt kan **exporteras som ett paket** (JSON + CSV + PDF-eventbok + media-lista) för långtidslagring.
- Publik historik (`history_items`) matas från arkivets utvalda sidor och galleri.
- Gallring: personuppgifter i arkiverade event (kontaktuppgifter till funktionärer, leverantörskontakter) rensas/pseudonymiseras enligt gallringsregel (förslag: 24 månader efter eventet) via schemalagt jobb; ekonomiunderlag ligger i bokföringssystemet.

---

## 7. Eventplanering

### 7.1 Uppgifter (kärnan)

Fält: titel, beskrivning (rik text), status (`backlog · todo · in_progress · blocked · in_review · done · cancelled`), prioritet (låg/normal/hög/kritisk), ansvarig (en person som *äger*), medhjälpare (0..n), team, start, deadline, uppskattad tid, milstolpe, förälder (deluppgifter, 2 nivåer), taggar, **externt utförare** (leverantör/organisation, ersätter statusen "Extern utförare" i dagens app), kopplingar (tillstånd, bokning, leverantör, zon, budgetpost, resurs), bilagor, checklista, bevakare, blockerad-orsak.

Regler som gör den *avancerad men användbar*:
- **Beroenden** (FS/SS/FF + fördröjning i dagar). Cykelkontroll i databasen. Om en föregångare försenas visas "Påverkar 4 uppgifter, nästa milstolpe flyttas 3 dagar" (beräknas i vyn `v_task_schedule_impact`), men datum flyttas aldrig automatiskt (förslag, inte tvång).
- **Hälsa**: varje uppgift och team får en färg (grön/gul/röd) *plus ikon och text*: röd = förfallen eller blockerad > 3 dagar; gul = deadline inom 3 dagar och ej påbörjad.
- **Vyer** (sparade per användare, delbara): Lista (tabell), Board (kolumner = status; behåller dagens fyra kolumnkänsla), Kalender, Tidslinje, "Mina", "Förfallna", "Utan ansvarig", "Blockerade", "Denna vecka".
- **Snabbinmatning**: rad längst upp i listan där man skriver `Beställ staket @anna !hög ons` och en uppgift skapas (parser för @, !, dag).
- **Mallar och återkommande**: uppgiftsmallar ("Boka scenrigg": 7 deluppgifter med relativa deadlines).
- **Bulkåtgärder**: markera flera, ändra status/ansvarig/team/deadline, flytta datum +/- n dagar.
- **Påminnelser**: notis 3 dagar före, på dagen, och dagligen när förfallen (max 1/dygn, stängs av per användare).

### 7.2 Tidslinje/Gantt
- Axel: vecka/månad, "idag"-linje, eventdatum markerat, helg skuggad.
- Rader grupperade på team eller milstolpe; staplar = start..deadline; pilar = beroenden; romber = milstolpar; kritisk linje markeras (längsta beroendekedja till vald milstolpe).
- Dra för att ändra datum, dra i kanten för längd, skapa beroende genom att dra mellan staplar. **Tangentbordsalternativ**: markera stapel, piltangenter flyttar en dag, Alt+pil ändrar längd (WCAG 2.5.7 dragalternativ). En "Tabellvy" med samma data är alltid tillgänglig.
- Zoom-nivåer och "Visa bara kritiska".
- Förhandsvisning av ändring ("detta flyttar 3 beroende uppgifter") innan spara när beroenden påverkas.
- Prestanda: virtualiserad rendering, max ~2 000 staplar utan problem; SVG på desktop, tabellfallback på mobil.

### 7.3 Milstolpar
Exempel: Datum spikat, Tillstånd klara, Biljettsläpp, Sponsorer låsta, Program klart, Bemanning klar, Rigg start, Event, Avslut/nedrigg, Ekonomisk uppföljning klar. En milstolpe har datum, ansvarig, **grindvillkor** (lista av uppgifter/tillstånd som måste vara klara) och status beräknas: *på spåret / i riskzonen / försenad*. Visas i dashboardens tidsremsa.

### 7.4 Checklistor
- Fristående eller kopplade till en post. **Mallar** med relativa tider ("Dagen före", "Öppning", "Stängning", "Rigg scen", "Brandskydd & utrymning").
- Punkt: text, ansvarig (valfri), klar-tid och vem, valfritt kräver foto/anteckning ("Brandsläckare kontrollerade: foto").
- Mobil-optimerad, stora träffytor, ångra bock i 5 s. Avvikelse ("kan ej slutföras") skapar uppgift automatiskt.

### 7.5 Riskregister
Fält: titel, kategori (väder, säkerhet, ekonomi, tillstånd, leverantör, personal, tekniskt, rykte), sannolikhet 1-5, konsekvens 1-5, **poäng** (genererad kolumn), åtgärd (förebygga), beredskapsplan (om det inträffar), ansvarig, granskningsdatum, status (öppen/övervakas/inträffad/stängd), kopplade uppgifter. Vy: värmekarta 5x5 + lista. Risker med poäng >= 15 syns i dashboarden. Kopieras och *omgranskas* nästa år. Exempel på förifyllda risker i mallen: oväder på festivalområdet, leverantör uteblir, ljudnivåklagomål, olycka/utrymning, låg biljettförsäljning, sponsor hoppar av, funktionärsbrist.

### 7.6 Budget och utfall
- **Struktur:** kategori (Scen & ljud, Hyra & material, Marknadsföring, Tillstånd & försäkring, Mat/bar-inköp, Priser, Administration, Intäkter: biljetter/sponsorer/bar/övrigt) → budgetpost.
- **Fyra nivåer per post:** *Planerat* (budget), *Åtagande* (offert/beställt), *Fakturerat*, *Betalt*; plus **prognos** (manuell eller = max(planerat, åtagande)). Poster kan ha moms (sats, avdragsrätt) så att beloppen jämförs exkl. moms.
- **Transaktioner** (`budget_entries`) kan skapas från: manuell inmatning, kvittofoto på mobilen, en bokning (artistarvode), en resurs (hyra), ett sponsoravtal (intäkt, från sponsorförslaget). Varje har bilaga, leverantör, fakturanummer, förfallodag, status.
- **Godkännande:** `approval_rules` (t.ex. belopp > 5 000 kr kräver `budget.approve`). Väntande godkännanden syns i "Att granska".
- **Baslinje:** "Lås budget" skapar en ögonblicksbild (`budget_baselines`); därefter visas förändring mot baslinjen.
- **Varningar:** post > 90 % förbrukad, åtagande > planerat, kategori över budget, förfallen faktura.
- **Intäktssida:** biljetter (läser från Pretix-modulen), sponsorer (från sponsormodulen), bar (från driftens försäljning), övrigt. Resultat = intäkter - kostnader, med bästa/sannolik/sämsta scenario (enkla multiplikatorer, ingen AI).
- **Export:** CSV per konto/kostnadsställe (kolumn `account_hint` valfritt) för import till bokföring. Ingen betalningsfunktion.

### 7.7 Resurslista, inköp och material
En tabell `resource_items` med typ: **inköp**, **hyra**, **lån**, **eget lager**. Fält: namn, antal/enhet, behövs senast, var det behövs (zon), leverantör/butik, uppskattad kostnad, kopplad budgetpost, ansvarig, status (`önskad → godkänd → beställd → levererad → retur`/`avbruten`).
- **Inköpsrunda** (mobilvy): grupperar öppna inköp per butik, bocka av i butiken, lägg kvitto (kamera) som `budget_entry`. Ersätter dagens `shopping_items`.
- **Materialöversikt:** hur mycket staket/bord/tält/toaletter som behövs per zon mot bekräftat (summa per resurs, glapp i rött).
- **Leveranser** (`deliveries`): leveransfönster, kaj/zon, kontaktperson, status ankommit/kontrollerat/avvikelse.

### 7.8 Leverantörer och kontakter
`organizations` (typ: leverantör, myndighet, artistagent, media, partnerförening) och `contacts`. Leverantör har kategori, tidigare år (historik: pris, betyg, anteckning "levererade sent 2026"), dokument (avtal, försäkring), betalvillkor. Kontaktuppgifter är PII-skyddade (`vendors.read_contacts`). Från leverantörskortet: "Skapa uppgift", "Ny kostnad", "Ring/maila".

### 7.9 Tillstånd och myndighetskontakter
Katalog `permit_types` med standardledtider, som kopieras till nya event. Exempel (verifiera mot kommunens och polisens aktuella regler innan produktion):
- Tillstånd för offentlig tillställning/allmän sammankomst (polisen, ordningslagen)
- Tillfälligt serveringstillstånd alkohol (kommunen)
- Registrering/anmälan livsmedel (miljö- och hälsoskydd)
- Brandskyddsdokumentation/samråd med räddningstjänst, max personantal
- Trafik: trafikanordningsplan/avstängning, markupplåtelse (kommun/Trafikverket)
- Musikrättigheter (STIM/SAMI), försäkring
- Personalliggare (för restaurangverksamhet; ägs av funktionärsförslaget)
- Bullerregler/ljudnivåer (kommunen)

Fält: typ, myndighet (organisation + kontakt), **senast ansökan** (= eventstart − ledtid, beräknat), status (`ej aktuellt · att göra · under arbete · inskickat · begärd komplettering · beviljat · avslag · utgånget`), diarienummer, avgift, giltighet, **villkor** (fritext + "skapa uppgift av villkor"), beslutsdokument (media). Sidan visar en **tillståndsstatusrad** och larmar när `senast ansökan` närmar sig. Exporterbart som "myndighetsmapp" (PDF).

### 7.10 Områdeskarta, ytor och platser
- **Karta** (MapLibre): bakgrund = ritad plan (bild med georeferens/CRS.Simple) eller flygfoto/ortofoto. Lager: zoner (polygoner: utställningsyta, scen, bar/mat, camping, parkering, entré, toaletter, första hjälpen, utrymningsvägar, rigg/lastning), objekt (punkter/rektanglar med rotation: tält, staket, toalett, kylbil, scen), el/vatten-punkter, flöden (publikväg, leveransväg, utryckningsväg).
- **Zon** har kapacitet (antal truckplatser/personer), yta (m², beräknad), ansvarig, regler ("endast leveranser före 10:00"), kopplade resurser/uppgifter.
- **Truckplatser**: rutnät eller numrerade platser inom zon; kopplas till truckprofilens anmälan (modul N) så att tilldelning syns på kartan.
- **Publicering:** objekt/zoner kan flaggas `publish_to_public`; då genereras publik POI (`map_pois`) automatiskt, med samma geometri. En källa till sanning för plan och publik karta.
- **Lager för olika målgrupper:** "Publik", "Produktion", "Säkerhet/utrymning", "El". Skriv ut som PDF i skala (A3).
- **Redigeringsregler:** dra/rotera/skala med snappning mot rutnät, ångra/gör om, lås objekt, versionsstämpel ("Layout v7").

### 7.11 Logistik, el och vatten
- **El/vatten/avlopp** (`utility_points`, `utility_loads`): uttag med kapacitet (A, faser), placering, matad zon; **laster** per förbrukare (scen 32 A trefas, kylbil, bar, utställare). Vy visar **belastning mot kapacitet** per punkt och totalt (rött vid > 80 %). Vattenpunkter med flöde/slang-längd; toalettantal mot förväntad publik (riktvärde som inställning).
- **Logistikplan:** tidsfönster för in-/utlastning per zon och dag (rigg, nedrigg), fordonsordning, körvägar, nyckel-/passerkortshantering. Konflikt: två leveranser samma kaj samma tid (exklusionsregel).
- **Material/utrustning:** se 7.7.

---

## 8. Program och artister

### 8.1 Datamodell (kort)
Artist (global, återanvänds mellan år) → **Bokning** per event (status: `förfrågan → förhandling → bekräftad → kontrakt skrivet → avstämd → genomförd`, eller `avbruten`) → **Programpass** (scen, start, slut, typ: spelning/ljudcheck/ombyggnad/ceremoni/parad/prisutdelning, publik ja/nej, status: hållen/bekräftad/avbokad) → **Teknisk rider** med **krav** (kanaler, backline, belysning, monitor, effektbehov, scenplott, hospitality, boende, transport).

### 8.2 Scenschema (vy 5)
Dagvy med en kolumn per scen och tidsaxel, dra-och-släpp för pass, färg per typ, ljudcheck och ombyggnad syns som skuggade block. **Tangentbordsflytt** (piltangenter 5 min, Shift = 15 min).

### 8.3 Konflikter (hårda och mjuka)
| Typ | Regel | Hur |
|---|---|---|
| Hård | Två pass på samma scen överlappar | Databas: `EXCLUDE USING gist (stage_id WITH =, during WITH &&) WHERE status <> 'cancelled'` |
| Hård | Samma artist på två scener samtidigt | Samma exklusion på `(booking_id, during)` |
| Mjuk | Byggtid mellan pass kortare än scenens minsta ombyggnadstid | Vy `v_program_conflicts`, gul varning |
| Mjuk | Pass slutar efter ljudcurfew (inställning, t.ex. 22:00) | Röd varning |
| Mjuk | Ridern kräver effekt/backline som inte är bekräftad | Rider-krav med status "ej löst" |
| Mjuk | Effektbehov summerat över scen > uttagskapacitet | Kopplas till `utility_loads` |
| Mjuk | Bokning utan kontrakt/arvode < 30 dagar före | Dashboard-varning |
| Mjuk | Publicerat pass ändras (publik tid) | Kräver granskningssteg, notis till webbredaktör |

### 8.4 Riders
Uppladdad PDF (media) + **strukturerad kravlista** som en person matar in/bockar (ingen automatisk tolkning i MVP). Varje krav: kategori, antal, vem tillhandahåller (artist/produktion/hyra), status, kostnad, leverantör, kopplad resurs. Aggregerad vy "Behov per scen" blir hyr-/inköpslista. Rider-versioner sparas; avvikelsemarkering när ny version kommer.

### 8.5 Körschema (run sheet)
Tidsordnad lista över *hela dagen* (inte bara scen): öppning, parad, prisceremoni, tävlingar, städning, nedrigg; ansvarig + kontakttelefon per rad; exporteras som PDF/utskrift och visas i Eventläge. Kan innehålla pass från scenschema (länkade, ändras en gång).

### 8.6 Publikt program
Pass med `public=true` och status bekräftad publiceras till webbens programblock via samma publiceringsflöde (se 9.5). Ändring av publicerat pass skapar en **publiceringsförändring** att godkänna. Tider i Europe/Stockholm; "lägg i kalender"-fil (ICS) genereras.

---

## 9. Hemsidans innehåll och publicering

### 9.1 Innehållstyper
| Typ (`kind`) | Struktur | Anmärkning |
|---|---|---|
| `page` | blocklista | Startsida, Om, Besöksinfo, Regler, Kontakt, Integritet |
| `news` | blocklista + meta (datum, bild, taggar, författare) | publiceringsdatum, schemaläggning |
| `faq_category` / `faq_item` | fråga + svar (rik text) | ordning, synlig sv/en |
| `gallery` | album (media-referenser) | bildtexter, kredit |
| `menu` | trädstruktur (länkar, ordning, språk) | huvudmeny, sidfot |
| `landing` | blocklista | kampanjsidor per år |

Statiska typade tabeller (`news_articles`, `faq_*`, `gallery_*`) ersätts av `content_pages` + publicerade vyer (`v_news`, `v_faq`) så att webben kan behålla typade hooks (`useNews()`).

### 9.2 Blockeditor
- **Block** (typ, props, valfria barn): Hero (bild/video, rubrik, CTA), Rik text, Bild, Bildspel/galleri (länk till album), Kolumner, Citat, Knappar/CTA, Accordion (FAQ-grupp), Video (inbäddning med samtycke), Info-ruta/banderoll (utan rubrik-semantik), Nedräkning, **Databundna block**: Program (live), Sponsorrutnät (live, per nivå), Truckar (utvalda), Karta (publik), Biljettknapp/-widget (Pretix), Nyhetslista, Senaste bilder.
- **Blockschema** = zod-schema per block + `schema_version`. Fel visas inline och blockerar publicering. Webbens renderare ignorerar okänd typ (framåtkompatibelt) och loggar.
- **Redigeringsupplevelse:** vänster blockpalett/disposition, mitten live-förhandsvisning (iframe av riktiga sajten i förhandsläge, växla mobil/surfplatta/dator), höger egenskaper. Flytta med dra eller med knappar "Flytta upp/ner" (tillgängligt). Kopiera/klistra blocket mellan sidor. Autospara var 2:a sekund till en autospara-version.
- **Rik text:** Tiptap med begränsad uppsättning (rubriknivå 2-4, fet/kursiv, listor, länk, citat); ingen råa HTML; rensning vid inklistring.
- **Delade block** (`shared_blocks`): en uppdatering slår igenom där blocket används (med varning "används på 6 sidor").
- **Frånkoppla från mall**: sidmallar (`template`) ger startstruktur; ändring av mall påverkar inte befintliga sidor.

### 9.3 Flerspråk (sv/en)
- En **sida**, flera **språkposter** (`content_page_locales`), varje med eget flöde, egen slug, egen publiceringsstatus.
- `sv` är källspråk. När sv-versionen ändras efter att en en-version skapades markeras en-posten **"Föråldrad"** (`is_stale`) med sidvis jämförelse.
- Översättningsvy: två kolumner (sv | en) block för block; saknade block markeras. Dashboard visar "Sidor utan engelsk version: 5".
- Fallback i webben: saknas en-version visas sv med språknotis, `hreflang` utelämnas.
- UI-strängar i själva sajten (knappar, formulär) ligger i i18n-filer i webbrepot, inte i CMS (undantag: ordlista för återkommande termer i `glossary` så att "Truckmeet", "Funktionär" översätts konsekvent).

### 9.4 SEO
Per språkpost: SEO-titel (längdmätare 50-60), meta-beskrivning (140-160), kanonisk URL, OG-bild (förslag: första bilden), `noindex`-flagga, strukturerad data (Event-schema för startsidan med datum/plats/biljetter; Article för nyheter; FAQPage för FAQ). Redirects-tabell (301) som skapas automatiskt när en slug ändras. Sitemap genereras vid publicering. SEO-kontroll i granskningen: saknad titel/beskrivning, dubblett-slug, bild utan alt-text, tom H1, flera H1.

### 9.5 Publiceringsflöde

```
   ┌────────┐ skicka in  ┌────────────┐ godkänn  ┌──────────┐ publicera ┌───────────┐
   │ Utkast ├───────────►│ Granskning ├─────────►│ Godkänd  ├──────────►│Publicerad │
   └───▲────┘            └─────┬──────┘          └────┬─────┘   (nu)    └─────┬─────┘
       │       begär ändring   │                      │ schemalägg            │ avpublicera
       └───────────────────────┘                      ▼                       ▼
                                               ┌────────────┐          ┌─────────────┐
                                               │Schemalagd  │─ tid ───►│ Avpublicerad│
                                               └────────────┘          └─────────────┘
```
- **Rollkrav:** `content.edit` skapar och ändrar utkast; `content.submit` skickar in; `content.review` kommenterar/begär ändring; `content.publish` godkänner/publicerar. Fyra-ögon-regel per innehållstyp (konfigurerbar: nyheter kan vara "Redaktör får publicera själv", startsida kräver granskning).
- **Publicera** (RPC `publish_page_locale`): validerar (blockscheman, alt-text, länkar, SEO, språk), kopierar versionen till `content_published`, uppdaterar status, skriver audit, triggar ombyggnad/cache-rensning (D3), skickar notis.
- **Schemalagd publicering/avpublicering:** `scheduled_publish_at`/`scheduled_unpublish_at`; ett schemalagt jobb (pg_cron → edge function `truckmeet-publish-due`) kör varje minut. UI visar tidszon (Europe/Stockholm) och "kvarstår" och kan avbryta. Missade körningar loggas och larmas.
- **Förhandsvisning:** (a) i editorn (utkastet renderas av sajtens riktiga komponenter), (b) **delbar länk** med token som går ut (`preview_tokens`, 7 dagar, återkallbar), hanteras av edge function som läser utkastet med service role. Utkast är aldrig åtkomliga för anon.
- **Publiceringskö** (vy 7): en lista över allt som väntar, är schemalagt eller nyligen publicerat. "Publicera valda tillsammans" = **utgåva** (`publish_batches`) så att startsida, nyhet och programändring går live samtidigt och kan **ångras som en enhet**.
- **Ångra publicering:** "Återställ föregående publicerade version" (en klick, loggas). 
- **Versionshistorik:** alla versioner visas med författare, tid, kommentar, typ (autospara/manuell/inskickad/publicerad); **diff** per block (text-diff och "bild ändrad"); återställ = skapa ny version som kopia. Autosparningar slås ihop efter 24 h (behåll senaste 20).
- **Samtidig redigering:** presence + mjuk lås per sida (`edit_locks`, 2 min TTL, förnyas), "Anna redigerar sedan 10:42, öppna ändå (skrivskyddad)". Skriv-krockar upptäcks med `based_on_version_id`; användaren får välja "behåll min/ta deras/jämför".

### 9.6 Nyheter, FAQ, galleri, menyer
- **Nyheter:** lista med status-flikar (Utkast, Granskning, Schemalagd, Publicerad, Arkiv). Fält för rubrik, ingress, bild, taggar, publiceringsdatum. Skicka som **nyhetsbrev** är en senare integration.
- **FAQ:** dra-ordna kategorier/frågor, sök, "vanligaste frågorna" från kontaktformulär (senare), synlig per språk.
- **Galleri:** album per event, mass-uppladdning, bildtexter/kredit/alt, sortering, omslag. Se mediabibliotek.
- **Menyer:** träd-redigerare (dra, indrag), länktyp: sida/nyhet/extern/ankare; kontroll mot trasiga länkar; separata menyer per språk.

---

## 10. Mediabibliotek

- **Gemensamt** bibliotek (global, med eventfilter), mappar + taggar + sökning (filnamn, alt, bildtext, kredit).
- **Metadata:** alt-text sv/en (obligatorisk för publik användning; dekorativ-flagga finns), bildtext, **fotografkredit**, **licens/rättigheter**, **utgångsdatum för rättigheter** (sponsorlogotyper, artistfoton), **samtycke för personer på bild** (GDPR; flagga + notering, identifierbara barn kräver vårdnadshavares medgivande), fokuspunkt för beskärning.
- **Uppladdning:** drag-och-släpp, flera filer, framdriftsindikator, återupptagbar; tillåtna typer (jpeg, png, webp, avif, svg [saneras], pdf, mp4 [länk/inbäddning rekommenderas]), maxstorlek per typ, EXIF-GPS rensas, filnamn normaliseras, dublettkontroll (hash).
- **Varianter:** Supabase Storage-transformationer eller edge function genererar `webp/avif` i flera bredder (400/800/1200/1920), `srcset` används i webben, `loading=lazy`, bredd/höjd lagras för att undvika layoutskift.
- **Användning:** `media_usages` visar var en bild används; **radering blockeras** om den används i publicerat innehåll (kan ersättas via "Byt överallt").
- **Rättighetsvarning:** dashboard-kort "7 bilder har rättigheter som går ut inom 30 dagar".
- **Bucket-regler:** publik bucket för publicerad media, privat bucket för dokument (avtal, riders, kvitton, tillståndsbeslut) med signerade URL:er; åtkomst styrs av samma `has_perm`.

---

## 11. Samarbete, audit och sök

### 11.1 Kommentarer och @omnämnanden
- Kommentarstråd på **alla** entiteter (uppgift, budgetpost, bokning, sida/version, risk, tillstånd, leverantör, zon). Rik text (fet, listor, länkar), bilagor, reaktioner (ett fåtal), redigerbara i 10 min med "redigerad"-märke, mjuk radering.
- **@omnämnande** av användare (och `@team`); omnämnd användare får notis och automatiskt **bevakning** av posten. Omnämnande av någon utan läsrätt varnar ("Anna kan inte se den här posten, vill du ge åtkomst?").
- **Blockkommentarer** på sidor (kommentera ett visst block i en version; löses upp/"löst").
- Beslut kan **fästas** ("Beslut: Scenen flyttas till norra ytan 2027-03-02").

### 11.2 Notiser
- Typer: tilldelad, omnämnd, kommentar på bevakad, deadline närmar/förfallen, statusändring på mitt, granskning begärd/godkänd/avslagen, publicering klar/misslyckad, budgetvarning, godkännande väntar, konflikt i program, tillstånd närmar ansökningsdag, roll ändrad.
- Kanaler: i-app (klockan, olästa-räknare), **push** (befintlig web push + Capacitor-tokens i barorder), **e-post** (edge function), **daglig/veckosammanfattning** (måndag 07:00 "Veckans läge").
- Inställningar per användare och per typ/kanal; tysta timmar; **gruppering** (10 kommentarer i samma tråd = en notis); aldrig notis till den som utförde ändringen.
- Notiscenter: flikar Alla/Olästa/Omnämnanden, "markera alla som lästa", klick leder till posten och rullar till kommentaren.

### 11.3 Audit log
- **Vad:** all skrivning på revisionsbelagda tabeller (generisk trigger), plus händelser som inte är radändringar: inloggning/MFA, rolländring, publicering/avpublicering, export, "visa som", massimport, kopiera event, signerad URL för känsligt dokument.
- **Innehåll:** tid, aktör (användare/system/edge function), åtgärd, entitet + läsbar etikett, **fältförändringar** (före/efter, bara ändrade fält, känsliga fält maskas), event, request-id, IP/user-agent (där det finns), orsak (valfri fritext vid känsliga åtgärder).
- **Oföränderlighet:** `INSERT`-bara för appen; trigger som vägrar UPDATE/DELETE; ingen policy för skrivning; (valfritt senare) hashkedja per rad för manipulationsskydd.
- **UI** (`/installningar/audit`, `audit.read` + MFA): filter på aktör, entitet, åtgärd, tid; "Visa historik" på varje post (samma data filtrerad); export CSV. Retention: 24 månader för operativt, längre för publicering/rolländringar; PII i loggen minimeras (id + etikett, inte e-post/telefon).
- Audit loggar *inte* ekonomisk bokföring (det görs i bokföringssystemet), men budgetändringar loggas fullt ut.

### 11.4 Mjuk radering och ångra
Alla entiteter har `deleted_at`. Radera = flytta till **Papperskorg** (30 dagar, `*.delete` att tömma). Efter radering visas toast med **Ångra** i 10 s. Hård radering endast via schemalagd gallring.

### 11.5 Global sök
- Index `search_index` (entitetstyp, id, event, titel, brödtext som `tsvector` med `swedish`-konfiguration + `pg_trgm` för stavfel, `required_perm`, url, uppdaterad). Uppdateras av triggers/jobb.
- **RLS på indexet** via `has_perm(required_perm, event_id)` så att ingen ser titlar de inte får läsa (budgetposter, arvoden).
- UI: Cmd+K palett, grupperade resultat (Uppgifter, Sidor, Personer, Leverantörer, Dokument, Kommandon), filtrera `typ:uppgift`, `@anna`, `event:2026`, `status:försenad`; senaste/öppnade; tangentbordsnavigering; markerad träff. Resultat inom 200 ms (index + begränsa till 20/grupp).
- "Sök i alla event" som växel (arkivsökning).

---

## 12. Dashboards, KPI och rapporter

### 12.1 Startsida "Idag" (per roll)
Rollmedveten: Eventansvarig ser helheten; Teamledare ser sitt team; Redaktör ser innehåll; Ekonomi ser budget. Widgetar kan döljas/ordnas per användare; en **standarduppsättning per roll** finns.

### 12.2 KPI-definitioner

| KPI | Definition | Källa | Visualisering |
|---|---|---|---|
| Biljettförsäljning | Sålda / mål; **kurva mot föregående år vid samma antal dagar kvar** | Pretix-läsmodell (förslag K), `kpi_snapshots` | Linjediagram med föregående års kurva + mål |
| Bemanning | Fyllnadsgrad pass: bekräftade / behövda, per team och dag; luckor | Funktionärsmodulen (L) | Staplar + lista "olösta pass" |
| Sponsorer mot mål | Bekräftad intäkt / mål, per nivå; pipeline (förfrågan→avtal) | Sponsormodulen (J) | Mätare + tratt |
| Budget | Planerat vs åtagande vs fakturerat vs betalt, per kategori; prognos för resultat | C | Staplar + resultatsiffra |
| Uppgifter som släpar | Antal förfallna, blockerade, utan ansvarig; per team; ålder på äldsta | B | Lista + trend |
| Milstolpar | Nästa 3 + status | B | Tidsremsa |
| Risker | Antal med poäng ≥ 15, ej granskade | B | Värmekarta mini |
| Tillstånd | Antal klara/ansökta/ej startade, närmaste `senast ansökan` | F | Statusrad |
| Program | Konflikter, bokningar utan kontrakt | G | Räknare |
| Innehåll | Väntar granskning, schemalagt, sidor utan en-version, trasiga länkar | H | Kort |
| Eventdag | Incheckade/biljetter (Pretix), försäljning bar, köer (Drift) | K, M | Live-tiles (Realtime) |

Alla siffror har **tooltip med definition**, "senast uppdaterad" och länk till underliggande lista. Färg används aldrig ensam (ikon + text). Dagliga ögonblicksbilder (`kpi_snapshots`) möjliggör jämförelse mellan år.

### 12.3 Rapporter och export
- **Standardrapporter:** Uppgifter per team/ansvarig, Försenat, Budget mot utfall (per kategori/post), Resultatprognos, Inköpslista per butik, Resurs- och materialbehov per zon, Leverantörslista med kontakt, Tillståndsstatus (myndighetsmapp), Riskregister, Scenschema (utskrift + ICS), Körschema (utskrift), Rider-sammanställning per scen, El-/vattenbelastning, Layoutkarta (PDF, skala), Publiceringslogg, Behörighetsöversikt ("vem har vad"), Audit (CSV).
- **Format:** CSV (alltid), XLSX, PDF (edge function, mallar med logotyp), ICS.
- **Eventbok** (PDF): en samlad "pärm" per år, genereras med ett klick inför eventet och vid arkivering.
- **Schemalagda rapporter:** veckovis e-post (måndag) "Läget inför Truckmeet 2027: X dagar kvar", till valda roller.
- **Export kräver `export.*` + loggas**, känsliga kolumner (arvoden, kontaktuppgifter) filtreras efter läsrätt.

---

## 13. Skärmlista och wireframes

### 13.1 Skärmlista (urval, med fas)
Plattform: Inloggning/MFA (1), Min profil & notisinställningar (1), Notiscenter (1), Sök/palett (1), Event-lista & skapa (1), Kopiera event-guide (1), Arkiv (2), Medlemmar & inbjudningar (1), Roller & matris (1), Team (1), Integrationer (2), Audit (1), Papperskorg (2).
Planering: **Idag** (1), Uppgifter lista/board/kalender (1), Uppgiftsdetalj (1), **Tidslinje** (1 lätt, 3 full), Milstolpar (2), Checklistor + mallar (2), Risker (2), Möten/beslut (3).
Ekonomi: **Budget** (1), Budgetpost-detalj (1), Godkännanden (2), Resurser/inköp (1), Inköpsrunda mobil (2), Leverantörer + kort (2), Leveranser (3).
Plats: **Karta** (2), Zoner & objekt (2), El & vatten (2), Tillstånd (2), Logistik (3).
Program: **Scenschema** (2), Artister (2), Bokning & rider (2), Körschema (2).
Webb: Sidlista (1), **Sidredigerare** (1), Nyheter (1), FAQ (1), Galleri (1), Menyer (2), Redirects/SEO (2), **Publiceringskö/granskning** (1), Mediabibliotek (1), Översättning (2).
Rapporter: Rapportlista (3), Rapportbyggare (3), Eventbok (3).

### 13.2 Vy 1. Idag / Översikt (Eventansvarig)
```
┌ Idag · Åseda Truckmeet 2027 ──────────── 187 dagar kvar · v.24 ───────────────┐
│ ▸ Milstolpar  ●────────●────────◐────────○────────○─────────▶ Event            │
│   Datum spikat ✓   Tillstånd (3/5)   Biljettsläpp 14 jan   Program klart       │
├───────────────────────────────┬────────────────────────────┬───────────────────┤
│ ATT GÖRA FÖR MIG (6)          │ BILJETTER                  │ BEHÖVER ÅTGÄRD    │
│ ☐ Beställ staket    ⚠ 2 dagar │  1 240 / 3 000   41 %      │ ⚠ 4 uppgifter     │
│ ☐ Svara polisen     ⚠ idag    │  ▁▂▃▅▆  (─ 2026: 1 050)    │   försenade       │
│ ☐ Godkänn nyhet     i dag     │  ▲ 18 % före förra året    │ ⚠ 2 tillstånd     │
│ [Visa alla]                   │                            │   ansökan nära    │
├───────────────────────────────┼────────────────────────────┤ ⚠ 3 att granska  │
│ BUDGET                        │ BEMANNING                  │   (webb)          │
│ Planerat  812 000 kr          │ Pass fyllda 58/120 (48 %)  │ ⚠ 1 budgetpost   │
│ Åtaget    536 400 kr  66 %    │ Tomma pass: Bar lör, Rigg  │   > 90 %          │
│ Betalt    201 000 kr          │ [Öppna bemanning]          │                   │
│ Prognos   ±0  (i balans)      │                            │ RISKER ≥ 15 (2)   │
├───────────────────────────────┴────────────────────────────┴───────────────────┤
│ SPONSORER  Mål 400 000 · Bekräftat 255 000 (64 %) · 3 i förhandling             │
│ SENASTE AKTIVITET   Anna publicerade "Programsläpp" · Erik kommenterade …       │
└──────────────────────────────────────────────────────────────────────────────────┘
Tomt tillstånd: "Inga uppgifter ännu. Kopiera förra årets plan eller skapa din första uppgift."
```

### 13.3 Vy 2. Uppgifter (lista + detaljpanel)
```
Planering › Uppgifter    [Lista|Board|Kalender|Tidslinje]   Vyer: Mina ▾   [＋ Ny uppgift]
Filter: Team ▾  Ansvarig ▾  Status ▾  Milstolpe ▾  Deadline ▾  Taggar ▾   [Rensa] [Spara vy]
Snabbrad: ＋ Skriv "Beställ staket @anna !hög ons" och tryck Enter
┌─┬──────────────────────────┬─────────┬────────┬────────┬────────┬──────┬──────────────────┐
│☐│ Uppgift                  │ Team    │ Ansv.  │ Deadl. │ Status │ Prio │ Beroenden        │
├─┼──────────────────────────┼─────────┼────────┼────────┼────────┼──────┼──────────────────┤
│☐│⚠ Beställ staket          │ Prod.   │ Anna   │ 9 mar  │ Pågår  │ Hög  │ ⛓ 1 blockerar     │
│☐│  Boka scenrigg           │ Prod.   │ Erik   │ 15 mar │ Att göra│ Norm │ ⛓ väntar på #212 │
│☐│● Ansök serveringstillst. │ Bar     │ Maria  │ 1 apr  │ Inskick│ Hög  │ 📎 Tillstånd      │
└─┴──────────────────────────┴─────────┴────────┴────────┴────────┴──────┴──────────────────┘
Valda: 2  [Ändra status ▾] [Tilldela ▾] [Flytta datum ▾] [Team ▾] [Radera]
                                                      ┌ Detalj (panel) ──────────────────┐
                                                      │ Beställ staket        [Pågår ▾]  │
                                                      │ Ansvarig Anna · Team Produktion  │
                                                      │ Start 1 mar → Deadline 9 mar     │
                                                      │ Beskrivning …                    │
                                                      │ Deluppgifter 2/4   ☑ ☑ ☐ ☐      │
                                                      │ Beroenden: ← Offert godkänd ✓    │
                                                      │ Kopplat: Budget "Staket 38 000"  │
                                                      │ Flik: Kommentarer | Historik     │
                                                      │ Anna: @erik kan du godkänna? 14:02│
                                                      └──────────────────────────────────┘
Tomt (filter): "Inga uppgifter matchar. [Rensa filter]"   Tomt (event): "Börja här: [Importera från 2026] [Ny uppgift]"
```

### 13.4 Vy 3. Tidslinje/Gantt
```
Planering › Tidslinje   Gruppera: Team ▾  Visa: Vecka ▾  [Kritisk linje ☐] [Tabellvy]   Idag ┊
                  │ mar   │ apr   │ maj   │ jun   │ jul   │ aug ▼Event
Milstolpar        │   ◆Tillstånd      ◆Biljettsläpp      ◆Program klart      ◆Rigg
Produktion        │
  Beställ staket  │ ████▒▒                                         
  Boka scenrigg   │      ██████──────►(beroende)
Bar               │
  Serveringstill. │   ████████████  ⚠ senast ansökan 1 apr
Webb              │
  Programsläpp    │                         ███████◆
Förklaring: █ klar-del  ▒ ej klar  ──► beroende  ◆ milstolpe  ┊ idag  ░ helg
Fokus: markera stapel → piltangenter flyttar ±1 dag, Alt+pil ändrar längd, Enter öppnar panel.
```

### 13.5 Vy 4. Budget
```
Ekonomi › Budget 2027      [Tabell|Per kategori]   [Lås baslinje] [Exportera ▾] [＋ Post]
Sammanfattning: Intäkter 905 000 · Kostnader 812 000 · Resultat plan +93 000 · Prognos +71 000
┌────────────────────────┬──────────┬──────────┬──────────┬──────────┬──────────┬────────┐
│ Post                   │ Planerat │ Åtaget   │ Fakturer.│ Betalt   │ Prognos  │ Avvik. │
├────────────────────────┼──────────┼──────────┼──────────┼──────────┼──────────┼────────┤
│▾ Scen & ljud           │ 210 000  │ 198 500  │  60 000  │  30 000  │ 205 000  │ +5 000 │
│   Scenrigg (Leverantör)│ 120 000  │ 120 000  │  60 000  │  30 000  │ 120 000  │    0   │
│   Ljudanläggning       │  90 000  │  78 500  │      0   │      0   │  85 000  │ +5 000 │
│▸ Marknadsföring        │  60 000  │ ...                                                  │
│▾ Intäkter: Sponsorer   │ 400 000  │ 255 000 (avtal) …                      🔗 Sponsormodul │
└────────────────────────┴──────────┴──────────┴──────────┴──────────┴──────────┴────────┘
Rad öppnad → panel: transaktioner (offert, faktura, betalning med bilaga), godkännanden, kommentarer, historik.
⚠ 90 %-varning: "Ljudanläggning åtagen 87 % av plan". Belopp: tusentalsavgränsare, höger-justerat, kr exkl. moms (växla "inkl. moms").
Behörighet: utan budget.read visas inte menyn; utan budget.write är alla fält skrivskyddade.
```

### 13.6 Vy 5. Scenschema
```
Program › Scenschema   Dag: [Fre][Lör ●][Sön]   Scener: ☑Huvudscen ☑Lilla scenen    [＋ Pass] [Konflikter (2)]
Tid   │ Huvudscen                         │ Lilla scenen
12:00 │                                   │ ░Ljudcheck░
13:00 │ ▓ Band A (bekräftad)              │ ▓ DJ Truck (hållen)
14:00 │ ▓▓▓▓▓▓                            │
14:30 │ ░ombyggnad 30 min░                │ ▓ Akustiskt
15:00 │ ▓ Band B  ⚠ rider: backline ej löst
…
22:00 │ ─── curfew ljudnivå 22:00 ───      
Konflikter-panel: ⚠ Band C slutar 22:20 (efter curfew) · ⚠ Band B kräver 2×32 A, uttag har 1×32 A
Dra pass för att flytta (Alt+pil flytta 5 min). Kollision hindras av databasen och visas direkt.
Publik-kolumn: ● visas på webben   ○ internt
```

### 13.7 Vy 6. Sidredigerare (block)
```
Webb › Sidor › Besöksinfo    [sv ▾ | en (föråldrad)]   Status: Utkast v14 · autosparat 14:05    [Förhandsvisa ▾] [Historik] [Skicka för granskning]
┌ Disposition ──────┬ Förhandsvisning (live) ─────────────────────────┬ Egenskaper ─────────┐
│ ▸ Hero            │  ┌───────────────────────────────────────────┐ │ Block: Rik text      │
│ ▸ Rik text   ◀    │  │ Besöksinfo                                │ │ Rubriknivå: H2 ▾     │
│ ▸ Accordion FAQ   │  │ Så tar du dig hit …                       │ │ [B I ⛓ •] text…      │
│ ▸ Karta (live)    │  └───────────────────────────────────────────┘ │ ⚠ Länk trasig (rad 3)│
│ ＋ Lägg till block│  [📱][▭][🖥]                                    │ ▸ SEO  ▸ Synlighet   │
│ SEO ✓  Alt-text ⚠ │                                                 │ ▸ Kommentarer (2)    │
└───────────────────┴─────────────────────────────────────────────────┴─────────────────────┘
Kvalitetskontroll före inskick: ☑ H1 finns  ☐ 1 bild saknar alt-text  ☑ SEO ifylld  ☑ Länkar  ☑ en-version (valfri)
Anna redigerar den här sidan sedan 14:01 – [Öppna skrivskyddad]
```

### 13.8 Vy 7. Publiceringskö och granskning
```
Webb › Publicering     Flikar: Väntar på mig (3) | Granskning (5) | Schemalagt (2) | Nyligen publicerat
┌───┬──────────────────────┬────────┬────────────┬───────────────┬───────────┬───────────────┐
│ ☐ │ Objekt               │ Språk  │ Författare │ Status        │ Ändring   │ Åtgärd        │
│ ☑ │ Startsida            │ sv     │ Erik       │ Granskning    │ +3 −1 block│ [Granska]    │
│ ☑ │ Nyhet: Programsläpp  │ sv, en │ Maria      │ Godkänd       │ ny        │ [Publicera…] │
│ ☐ │ FAQ: Camping         │ sv     │ Erik       │ Schemalagd 12/3 08:00 │   │ [Avbryt]     │
└───┴──────────────────────┴────────┴────────────┴───────────────┴───────────┴───────────────┘
Markerade: 2 → [Publicera som utgåva…] (nu eller 2027-03-12 08:00 Europe/Stockholm)
Granska-vy: sida-vid-sida diff (publicerad | utkast) + förhandsvisning + kvalitetskontroller + [Godkänn] [Begär ändring]+kommentar
Bekräftelsedialog: "Du publicerar 2 objekt på asedatruckmeet.se nu. [Publicera] [Avbryt]" (kräver MFA om äldre än 30 min)
```

### 13.9 Vy 8. Områdeskarta
```
Plats › Karta    Lager: ☑Zoner ☑Objekt ☑El ☐Vatten ☑Flöden   Målgrupp: [Produktion ▾]   Layout v7 [Spara version]
┌ Verktyg ┬──────────────── Karta ──────────────────────────────┬ Egenskaper ───────────────┐
│ ▭ Zon   │   ┌──────────┐   ┌────────────┐                      │ Zon: Utställning Norr     │
│ ⬤ Objekt│   │Utställn. │   │ Huvudscen  │  ⚡ ⚡                │ Kapacitet 60 truckar      │
│ ⚡ El   │   │ Norr     │   └────────────┘                      │ Yta 4 200 m²              │
│ 💧 Vatten│   └──────────┘      ┌────┐ WC                       │ Ansvarig Erik             │
│ ➜ Flöde │   Parkering          │Bar │                           │ Publik karta ☑            │
│ 📏 Mått │                                                        │ Resurser (3) Uppgifter (2)│
│ 🔒 Lås  │                                                        │ Kommentarer               │
└─────────┴──────────────────────────────────────────────────────┴───────────────────────────┘
Statusrad: Totalt el 128 A av 160 A (80 %) ⚠ · Toaletter 14 av 18 behövs ⚠ · Skala 1:500 · [Skriv ut A3]
Tangentbord: Tab väljer objekt, piltangenter flyttar 0,5 m, Delete tar bort (ångra Ctrl+Z).
```

### 13.10 Vy 9. Roller och behörigheter
```
Inställningar › Roller        [Roller|Medlemmar|Matris|Inbjudningar]        [＋ Ny roll] [＋ Bjud in]
Matris (läs/ändra/godkänn):
                         Ägare  Eventans. Prod.led Ekonomi Program Redaktör Teamledare Extern
Uppgifter                  A      S        S       L       L       L        S(team)    L(egna)
Budget                     A      G        L       A       L(egna) –        L(team)    –
Program & bokningar        A      S        S       L       S       L        L          L(egen)
Webb: redigera             A      S        L       –       L       S        L          –
Webb: publicera            A      G        –       –       –       –        –          –
Roller & audit             A      L        –       L       –       –        –          –
Medlemmar:  Anna Svensson  Eventansvarig · alla event · MFA ✓                [Ändra] [Visa som]
            Erik Persson   Produktionsledare · 2027 · team Prod · utgår 31 aug  [Ändra]
            Lisa (extern)  Extern · 2027 · zon-leverans · utgår om 12 dagar ⚠  [Förläng]
Ändringar bekräftas med sammanfattning ("Erik får: skriva uppgifter, läsa budget") och loggas.
"Vem har åtkomst till Budget 2027?" → sök och se lista.
```

### 13.11 Vy 10. Event och arkiv (inkl. kopiera)
```
Inställningar › Event              [Aktiva|Arkiv]                         [＋ Skapa event ▾ Kopiera från 2026]
┌ 2027 ● Publik aktiv ── planering ── 187 dagar kvar ─────────────────────────────┐
│ 12–14 aug · Åseda Folkets park · Skapad som kopia av 2026 · Status ▾            │
│ [Öppna] [Ändra datum] [Aktivera publik] [Arkivera…]                             │
└──────────────────────────────────────────────────────────────────────────────────┘
┌ 2026 ○ Arkiverad ── skrivskyddad ───────────────────────────────────────────────┐
│ Biljetter 2 412 · Resultat +64 000 kr · 118 funktionärer · [Visa nyckeltal] [Exportera paket] │
└──────────────────────────────────────────────────────────────────────────────────┘
Kopieringsguide: 1 Källa & datum → 2 Välj innehåll (antal) → 3 Förhandsgranska (varningar) → 4 Kör → 5 Retrospektiv
Arkivera: kräver bekräftelse med eventår inskrivet; visar vad som blir skrivskyddat; exporterar eventbok först.
```
*(Datumexempel är illustrativa, inte beslutade.)*

---

## 14. Designsystem

### 14.1 Tokens
Definieras som CSS-variabler och Tailwind-preset (`admin-tokens`), ljust och mörkt läge, plus **kompakt/bekväm täthet**.

| Token | Förslag |
|---|---|
| Färg: varumärke | Amber/diesel från sajten för accent (knappar primär, fokus) |
| Färg: neutral | 10 steg grå (bakgrund, ytor, kant, text) |
| Färg: semantik | `success`, `warning`, `danger`, `info`, `neutral` — varje med bakgrund, kant, text, ikon. **Status = färg + ikon + text, aldrig bara färg.** |
| Kontrast | Brödtext ≥ 4,5:1, stor text och UI-komponenter ≥ 3:1; verifieras i CI mot tokens (script) |
| Typografi | Systemfont/Inter; skala 12/14/16/20/24/32; tabelltext 14; `font-variant-numeric: tabular-nums` för belopp |
| Spacing | 4 px-skala (4, 8, 12, 16, 24, 32, 48) |
| Radie | 6 (kontroller), 10 (kort), 14 (paneler) |
| Skuggor | 3 nivåer; mörkt läge använder kant istället |
| Rörelse | 120-200 ms; respekterar `prefers-reduced-motion` |
| Fokus | Synlig 2 px ring + 2 px offset, aldrig `outline: none` utan ersättning |
| Träffyta | ≥ 24x24 px desktop (WCAG 2.2), ≥ 44x44 px mobil |
| Z-index | Skala: sticky, drawer, modal, toast, palette |

### 14.2 Komponentbibliotek (`src/admin/ui`)
**Layout:** `AppShell`, `SidebarNav`, `Topbar`, `EventSwitcher`, `PageHeader` (titel, brödsmula, åtgärder), `SplitPane` (lista + drawer), `Drawer`, `Modal`, `Tabs`, `Card`, `Stack/Grid`.
**Data:** `DataTable` (se 14.4), `FilterBar`, `SavedViews`, `Pagination/InfiniteList`, `KanbanBoard`, `Timeline/Gantt`, `CalendarGrid`, `StageGrid`, `MapCanvas`, `KpiTile`, `Sparkline`, `ActivityFeed`, `DiffViewer`.
**Inmatning:** `TextField`, `NumberField`, `MoneyField` (öre internt, kr i UI), `DateField/DateRange` (sv-SE, veckonummer, tangentbord), `TimeField`, `Select/Combobox`, `UserPicker`, `TeamPicker`, `TagInput`, `RichText` (Tiptap), `BlockEditor`, `MediaPicker`, `FileDropzone`, `Switch`, `Checkbox`, `RadioGroup`, `ColorField`.
**Återkoppling:** `StatusBadge`, `PriorityBadge`, `HealthBadge`, `Toast` (med Ångra), `InlineAlert`, `ConfirmDialog` (typad bekräftelse för destruktiva åtgärder), `Skeleton`, `EmptyState`, `ErrorState`, `PermissionGate` (`<Can perm="budget.read">`, `useCan()`), `ApprovalBar`, `CommentThread`, `MentionInput`, `NotificationBell`, `CommandPalette`, `Avatar/AvatarStack`.
**Regel:** varje komponent har Storybook-berättelse, a11y-test (axe), tangentbordstest och dokumenterade tillstånd (default, hover, fokus, disabled, error, loading, tom).

### 14.3 Tomma tillstånd, laddning och fel
- **Tre sorters tomt:** (1) *första gången* (förklaring + primär åtgärd + "importera från förra året"), (2) *inga träffar* ("Inga uppgifter matchar dina filter" + `Rensa filter`), (3) *ingen behörighet* ("Du har inte åtkomst till Budget. Be en Ägare om rollen Ekonomi." med knapp "Begär åtkomst" som skapar notis).
- Exempeltexter: *Uppgifter*: "Inget att göra ännu. Skapa första uppgiften eller kopiera planen från 2026." *Riskregister*: "Inga risker registrerade. Börja med väder, säkerhet och leverantörer." *Publiceringskö*: "Allt är publicerat. Skapa en nyhet eller redigera en sida." *Notiser*: "Du är ikapp."
- **Laddning:** skeletons som matchar layouten (inte spinner på hela sidan); optimistiska uppdateringar med återgång vid fel.
- **Fel:** människovänligt, förklarar vad som hände och vad man kan göra ("Kunde inte spara. Din ändring finns kvar, försök igen"), felkod för support, ingen tyst felsvallning.

### 14.4 Tabeller och filter
- **DataTable-standard:** sticky rubrik, sortering (flera kolumner), kolumnval och bredd (sparas), densitet, radval (checkbox + Shift-markering), bulkåtgärdsrad, inline-redigering på dubbelklick/Enter, tangentbordsnavigation (piltangenter), radmeny (`…`), virtualisering > 200 rader, serverpaginering/sortering/filtrering > 1 000 rader, **CSV-export av aktuell vy**.
- **Filter:** chips ovanför tabellen ("Ansvarig: Anna ✕"), "Fler filter"-meny, fritextsökning i tabellen, **sparade vyer** (privata/delade/standard per roll), URL speglar filter (delningsbar). Filtervärden för användare/team/status är flervalsfält. Aktivt filter visas alltid synligt, med antal träffar ("23 av 148").
- **Numeriska kolumner** högerjusterade, summarad i sidfot, negativa tal med minustecken (inte bara röda).
- **Mobil:** tabeller blir kortlistor med de 3 viktigaste fälten; filter i bottensheet.

### 14.5 Innehåll och språk
Korta verb ("Spara", "Skicka för granskning"), "du"-tilltal, konsekvent terminologi (ordlista), inga förkortningar utan förklaring, datum "9 mar 2027" / "v.10", tid 24 h, belopp "12 500 kr". Felmeddelanden säger *vad* och *hur man åtgärdar*.

---

## 15. Kvalitet: validering, tillgänglighet, prestanda, test

**Validering**
- Samma regler två gånger: zod i klienten (direkt feedback, inline vid fält, sammanfattning överst vid submit med länkar till fel) och **CHECK/FK/EXCLUDE/trigger** i databasen. Klientens validering är bekvämlighet, databasens är sanningen.
- Domänregler som constraints: slut efter start, belopp ≥ 0 (utom krediter), ingen cykel i beroenden, ingen dubbelbokad scen, slug unik per språk/event, endast ett publikt aktivt event.
- Publiceringsspärrar (hårda): ogiltigt blockschema, publik bild utan alt-text, tom H1, trasig intern länk, saknad SEO-titel. Varningar (mjuka): kort meta-beskrivning, saknad en-version, ej optimerad bild.
- Importer (CSV/Excel för uppgifter, leverantörer, budget) går via förhandsgranskning med radvisa fel.

**Tillgänglighet (WCAG 2.2 AA som acceptanskrav för admin och för publicerat innehåll)**
- Radix-primitiver ger korrekt roller/fokus; landmärken (`header/nav/main`), "Hoppa till innehåll", sidtitlar per route, fokus flyttas till rubrik vid route-byte, `aria-live` för toasts/laddning, fokusfällor i modaler som återställer fokus.
- Dra-och-släpp har **alltid** tangentbordsalternativ (2.5.7), t.ex. Gantt, scenschema, blockordning, kanban ("Flytta till…").
- Färg aldrig ensam bärare; kontrasttester på tokens i CI; `prefers-reduced-motion`, `prefers-color-scheme`; zoom 200 %/reflow 320 px utan horisontell scroll (utom kartan/Gantt som har tabellalternativ).
- Formulär: synliga etiketter, hjälptext kopplad med `aria-describedby`, felmeddelanden kopplade, autoComplete där relevant.
- **Innehåll för publik sajt:** alt-text-krav, rubrikhierarki-lint, länktexter ("Läs mer om serveringstillstånd", inte "klicka här"), språkattribut per sida/stycke, videor med textning (flagga i media), tillräcklig kontrast i blockens färgval (palett begränsad till godkända kombinationer).
- Test: `axe-core` i Playwright på varje nyckelvy; manuell skärmläsartest (NVDA/VoiceOver) per release på 5 kärnflöden; WCAG-checklista i PR-mallen.

**Prestanda**
- Budget: initial JS ≤ 200 kB gz för skalet; varje modulroute ≤ 150 kB gz, lazy-laddad; tunga bibliotek (Tiptap, MapLibre, Gantt) endast i sina routes. LCP < 2,5 s på 4G för listvyer, interaktion < 200 ms (INP).
- Data: TanStack Query med nycklar per event, `staleTime` och selektiv invalidering; server-side paginering och filtrering; **index** på `(event_id, status, due_date)` m.fl.; endast nödvändiga kolumner (`select` explicit); `count` approximeras på stora tabeller.
- RLS-prestanda: `has_perm` är `STABLE` och anropas som `(select has_perm(...))` så att Postgres räknar den en gång per fråga (initplan); permissionuppslagning indexeras; mät med `EXPLAIN` i CI mot realistisk datamängd.
- Bilder via varianter/`srcset`; webbplatsen förrenderas (D3); cache-header på publicerat innehåll; Realtime begränsat till få kanaler.
- Mätning: Web Vitals till eget loggbord, Lighthouse CI på publika sidor, Supabase-loggar för långsamma frågor (> 200 ms).

**Test**
- **pgTAP/SQL-tester för RLS:** en testmatris roll × tabell × operation (kan/kan inte) körs i CI; ett test som misslyckas om någon tabell i `truckmeet` saknar RLS eller har `anon`-skrivning.
- Enhetstester (zod-scheman, datumlogik, kopieringsfunktion med fixture-event), integrationstester av RPC:er (publicera, kopiera event), Playwright för kärnflöden (skapa uppgift, publicera sida, kopiera event, rollbyte).
- Visuella regressionstester på komponentbiblioteket (Storybook).

---

## 16. Hur modulerna hänger ihop

| Från | Till | Mekanism |
|---|---|---|
| Sponsorer (J) | Budget (C) | Sponsoravtal skapar intäktsposter (`source_type='sponsor_agreement'`); mål → KPI |
| Sponsorer (J) | Webb (H) | Databundet sponsorblock läser `sponsors_published`; ändring av logotyp/nivå kräver publicering via samma kö |
| Sponsorer (J) | Uppgifter (B) | Leveranser ("logotyp på scenbanner") blir uppgifter med deadline |
| Biljetter/Pretix (K) | Dashboard (I) | Försäljningsläsmodell + dagliga snapshots; jämförelse mot förra året |
| Biljetter/Pretix (K) | Budget (C) | Förväntad och bokförd intäkt (biljetter) |
| Biljetter/Pretix (K) | Webb (H) | Biljettblock/knapp läser `pretix_shop_url` och produktmeta; Pretix är sanning för pris/saldo (token aldrig i webbläsare) |
| Funktionärer (L) | Planering (B) | Bemanningsbehov utgår från team/pass; luckor syns i dashboard; uppgifter kan skapas från tomma pass |
| Funktionärer (L) | Roller (A) | Funktionär = roll med begränsad scope; tillfälliga roller för eventdagen |
| Funktionärer (L) | Drift (M) | Personalliggare och pass delar användare och team |
| Program (G) | Budget (C) | Bokning med arvode skapar åtagande-post |
| Program (G) | Plats (E) | Scen = zon; rider-effekt → `utility_loads` |
| Program (G) | Webb (H) | Publika pass → programblock |
| Resurser (D) | Budget (C) / Plats (E) | Resurs har budgetpost och zon; leverans → kaj |
| Tillstånd (F) | Uppgifter (B) | Tillstånd skapar uppgifter (ansökan, komplettering, villkor) och milstolpar |
| Plats (E) | Webb (H) | Publika zoner/objekt → `map_pois` |
| Alla | Audit/Sök/Notiser (A) | Generiska triggers och `entity_links` |

**Delad infrastruktur:** `profiles`, `teams`, `member_roles`, `entity_links`, `comments`, `attachments`, `notifications`, `search_index`, `audit_log` används av *alla* moduler, inklusive de som beskrivs i övriga förslag. Övriga förslag ska **inte** införa egna roll-/kommentar-/audit-mekanismer utan använda dessa.

---

## 17. Datamodell (SQL-skiss)

> Skiss för diskussion, inte körbar migration. Schema `truckmeet`. Tider `timestamptz`, belopp i **öre** (`bigint`), id `uuid default gen_random_uuid()`. Alla event-scopade tabeller har `event_id`, `created_at`, `updated_at`, `created_by`, `deleted_at` (utelämnat nedan för korthet där det inte är centralt). Enum-liknande värden som `text CHECK` för enkla migrationer.

```sql
create extension if not exists btree_gist;
create extension if not exists pg_trgm;
set search_path = truckmeet, public;

-- ============ 1. EVENT ============
create table events (
  id uuid primary key default gen_random_uuid(),
  series_key text not null default 'asedatruckmeet',
  year int not null,
  name text not null,
  slug text not null,
  status text not null default 'planning'
    check (status in ('planning','announced','tickets_on_sale','event_week','live','finished','archived')),
  starts_at timestamptz not null,
  ends_at timestamptz not null check (ends_at > starts_at),
  timezone text not null default 'Europe/Stockholm',
  location text not null default 'Åseda Folkets park',
  is_public_active boolean not null default false,
  is_template boolean not null default false,
  copied_from_event_id uuid references events(id),
  archived_at timestamptz,
  settings jsonb not null default '{}',      -- curfew, min_changeover, toalett_per_100 m.m.
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (series_key, year)
);
create unique index events_one_public_active on events (is_public_active) where is_public_active;

create function event_is_open(p_event uuid) returns boolean
language sql stable as $$
  select exists (select 1 from events e where e.id = p_event and e.status <> 'archived')
$$;

-- ============ 2. IDENTITET, TEAM, ROLLER, PERMISSIONER ============
create table profiles (
  user_id uuid primary key references auth.users(id) on delete cascade,
  display_name text not null,
  phone text,                                   -- PII, skyddas av people.read_pii
  locale text not null default 'sv',
  notification_prefs jsonb not null default '{}',
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);

create table teams (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references events(id) on delete cascade,
  key text not null, name text not null, color text,
  lead_user_id uuid references profiles(user_id),
  unique (event_id, key)
);

create table permissions (
  code text primary key,                        -- 'tasks.write'
  module text not null,
  description text not null,
  sensitive boolean not null default false,
  requires_mfa boolean not null default false
);

create table roles (
  id uuid primary key default gen_random_uuid(),
  key text not null unique,                     -- 'event_manager'
  name text not null, description text,
  is_system boolean not null default false
);

create table role_permissions (
  role_id uuid references roles(id) on delete cascade,
  permission_code text references permissions(code) on delete cascade,
  primary key (role_id, permission_code)
);

create table member_roles (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references profiles(user_id) on delete cascade,
  role_id uuid not null references roles(id),
  event_id uuid references events(id) on delete cascade,   -- null = alla event
  team_id uuid references teams(id) on delete cascade,     -- null = hela eventet
  granted_by uuid references profiles(user_id),
  granted_at timestamptz not null default now(),
  expires_at timestamptz,
  revoked_at timestamptz,
  note text
);
create index member_roles_lookup on member_roles (user_id) where revoked_at is null;

-- Kärnfunktionen för RLS. Teamscope gäller bara när anroparen anger team.
create function has_perm(p_perm text, p_event uuid default null, p_team uuid default null)
returns boolean language sql stable security definer set search_path = truckmeet, public as $$
  select exists (
    select 1
    from member_roles mr
    join role_permissions rp on rp.role_id = mr.role_id and rp.permission_code = p_perm
    join permissions p on p.code = rp.permission_code
    where mr.user_id = (select auth.uid())
      and mr.revoked_at is null
      and (mr.expires_at is null or mr.expires_at > now())
      and (mr.event_id is null or mr.event_id = p_event)
      and (mr.team_id  is null or mr.team_id  = p_team)
      and (not p.requires_mfa or (select auth.jwt() ->> 'aal') = 'aal2')
  )
$$;

-- ============ 3. AUDIT ============
create table audit_log (
  id bigint generated always as identity primary key,
  occurred_at timestamptz not null default now(),
  event_id uuid,
  actor_id uuid,
  actor_kind text not null default 'user' check (actor_kind in ('user','system','edge_function','import')),
  action text not null,                         -- insert|update|delete|publish|unpublish|permission_change|export|login|copy_event
  entity_type text, entity_id uuid, entity_label text,
  changes jsonb,                                -- { "fält": {"old":..., "new":...} }
  request_id text, ip inet, user_agent text, reason text
);
create index audit_entity on audit_log (entity_type, entity_id, occurred_at desc);
create index audit_event_time on audit_log (event_id, occurred_at desc);
-- Append-only: ingen UPDATE/DELETE-policy + trigger som vägrar.
create function audit_log_immutable() returns trigger language plpgsql as
$$ begin raise exception 'audit_log är oföränderlig'; end $$;
create trigger audit_no_update before update or delete on audit_log
  for each row execute function audit_log_immutable();
-- Generisk radtrigger audit_row() kopplas på revisionsbelagda tabeller; skriver endast ändrade fält.

-- ============ 4. PLANERING ============
create table milestones (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references events(id) on delete cascade,
  title text not null, target_date date not null,
  owner_id uuid references profiles(user_id),
  is_gate boolean not null default false,
  sort int not null default 0
);

create table tasks (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references events(id) on delete cascade,
  parent_id uuid references tasks(id) on delete cascade,
  team_id uuid references teams(id) on delete set null,
  milestone_id uuid references milestones(id) on delete set null,
  title text not null,
  description text,                              -- rik text (markdown/Tiptap-JSON)
  status text not null default 'todo'
    check (status in ('backlog','todo','in_progress','blocked','in_review','done','cancelled')),
  priority text not null default 'normal' check (priority in ('low','normal','high','critical')),
  owner_id uuid references profiles(user_id),
  external_org_id uuid,                          -- extern utförare -> organizations(id)
  start_date date,
  due_date date,
  due_rel_days int,                              -- dagar relativt eventstart (för kopiering)
  estimate_hours numeric(6,1),
  blocked_reason text,
  tags text[] not null default '{}',
  completed_at timestamptz, completed_by uuid references profiles(user_id),
  row_version int not null default 1,            -- optimistisk låsning
  created_by uuid references profiles(user_id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz,
  check (start_date is null or due_date is null or start_date <= due_date)
);
create index tasks_board on tasks (event_id, status, due_date) where deleted_at is null;
create index tasks_owner on tasks (owner_id, status) where deleted_at is null;
create index tasks_search on tasks using gin (to_tsvector('swedish', title || ' ' || coalesce(description,'')));

create table task_assignees (task_id uuid references tasks(id) on delete cascade,
  user_id uuid references profiles(user_id), primary key (task_id, user_id));

create table task_dependencies (
  task_id uuid references tasks(id) on delete cascade,
  depends_on_id uuid references tasks(id) on delete cascade,
  kind text not null default 'FS' check (kind in ('FS','SS','FF')),
  lag_days int not null default 0,
  primary key (task_id, depends_on_id), check (task_id <> depends_on_id)
);  -- + trigger som förbjuder cykler (rekursiv CTE)

create table checklists (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references events(id) on delete cascade,
  entity_type text, entity_id uuid, title text not null, template_key text
);
create table checklist_items (
  id uuid primary key default gen_random_uuid(),
  checklist_id uuid not null references checklists(id) on delete cascade,
  text text not null, sort int not null default 0,
  assignee_id uuid references profiles(user_id), due_at timestamptz,
  requires_note boolean not null default false,
  done_at timestamptz, done_by uuid references profiles(user_id), note text
);

create table risks (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references events(id) on delete cascade,
  title text not null, category text not null,
  likelihood smallint not null check (likelihood between 1 and 5),
  impact smallint not null check (impact between 1 and 5),
  score smallint generated always as (likelihood * impact) stored,
  mitigation text, contingency text,
  owner_id uuid references profiles(user_id),
  status text not null default 'open' check (status in ('open','watching','occurred','closed')),
  review_on date
);

create table entity_links (               -- uppgift↔tillstånd/bokning/zon/leverantör/budgetpost m.m.
  id uuid primary key default gen_random_uuid(),
  event_id uuid references events(id) on delete cascade,
  from_type text not null, from_id uuid not null,
  to_type text not null,   to_id uuid not null,
  unique (from_type, from_id, to_type, to_id)
);

-- ============ 5. EKONOMI ============
create table budget_categories (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references events(id) on delete cascade,
  parent_id uuid references budget_categories(id),
  kind text not null check (kind in ('cost','income')),
  code text, name text not null, sort int not null default 0
);

create table budget_lines (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references events(id) on delete cascade,
  category_id uuid not null references budget_categories(id),
  team_id uuid references teams(id),
  owner_id uuid references profiles(user_id),
  name text not null,
  planned_ore bigint not null default 0,
  vat_rate numeric(4,2) not null default 25.00,
  vat_deductible boolean not null default false,       -- ideell förening: ofta ej avdragsgill
  forecast_ore bigint,                                   -- manuell prognos, annars beräknad i vy
  locked boolean not null default false,
  note text
);

create table budget_entries (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references events(id) on delete cascade,
  line_id uuid not null references budget_lines(id),
  kind text not null check (kind in ('commitment','invoice','payment','income_expected','income_received')),
  amount_ore bigint not null,                           -- exkl. moms
  vat_ore bigint not null default 0,
  occurred_on date not null, due_on date,
  organization_id uuid,                                 -- leverantör/part
  reference text,                                       -- fakturanr
  status text not null default 'draft' check (status in ('draft','pending_approval','approved','rejected','void')),
  approved_by uuid references profiles(user_id), approved_at timestamptz,
  source_type text, source_id uuid,                     -- bokning, resurs, sponsoravtal...
  attachment_media_id uuid,
  created_by uuid references profiles(user_id)
);
create index budget_entries_line on budget_entries (line_id, kind);

create table budget_baselines (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references events(id) on delete cascade,
  label text not null, taken_at timestamptz not null default now(),
  taken_by uuid references profiles(user_id), snapshot jsonb not null
);
create table approval_rules (
  id uuid primary key default gen_random_uuid(),
  event_id uuid references events(id), scope text not null default 'budget_entry',
  min_amount_ore bigint not null, required_permission text not null references permissions(code)
);

create view v_budget_line_status with (security_invoker = true) as
select l.id as line_id, l.event_id, l.category_id, l.planned_ore,
  coalesce(sum(e.amount_ore) filter (where e.kind='commitment' and e.status='approved'),0) as committed_ore,
  coalesce(sum(e.amount_ore) filter (where e.kind='invoice'    and e.status='approved'),0) as invoiced_ore,
  coalesce(sum(e.amount_ore) filter (where e.kind='payment'    and e.status='approved'),0) as paid_ore
from budget_lines l left join budget_entries e on e.line_id = l.id
group by l.id;

-- ============ 6. RESURSER, ORGANISATIONER, TILLSTÅND ============
create table organizations (
  id uuid primary key default gen_random_uuid(),
  kind text not null check (kind in ('vendor','authority','agent','media','partner','other')),
  name text not null, org_no text, category text, website text, notes text,
  deleted_at timestamptz
);
create table contacts (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid references organizations(id) on delete cascade,
  name text not null, role text, phone text, email text,   -- PII: vendors.read_contacts
  gdpr_note text, retention_until date
);

create table resource_items (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references events(id) on delete cascade,
  kind text not null check (kind in ('purchase','rental','loan','owned')),
  name text not null, quantity numeric not null default 1, unit text,
  needed_by date, zone_id uuid, vendor_id uuid references organizations(id),
  budget_line_id uuid references budget_lines(id), owner_id uuid references profiles(user_id),
  est_cost_ore bigint,
  status text not null default 'wanted'
    check (status in ('wanted','approved','ordered','delivered','returned','cancelled'))
);

create table permit_types (
  id uuid primary key default gen_random_uuid(),
  name text not null, authority_org_id uuid references organizations(id),
  lead_time_days int not null default 30, checklist_template text
);
create table permits (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references events(id) on delete cascade,
  permit_type_id uuid references permit_types(id),
  name text not null, authority_org_id uuid references organizations(id),
  status text not null default 'todo'
    check (status in ('not_needed','todo','drafting','submitted','more_info','approved','rejected','expired')),
  apply_by date, submitted_at date, decided_at date, valid_from date, valid_to date,
  reference_no text, fee_ore bigint, conditions text,
  owner_id uuid references profiles(user_id), decision_media_id uuid
);

-- ============ 7. PLATS, EL/VATTEN ============
create table site_maps (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references events(id) on delete cascade,
  name text not null, base_media_id uuid, crs text not null default 'image',
  layout_version int not null default 1
);
create table site_zones (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references events(id) on delete cascade,
  map_id uuid not null references site_maps(id) on delete cascade,
  kind text not null, name text not null,
  geom jsonb not null,                       -- GeoJSON (eller PostGIS geometry senare)
  capacity int, rules text, owner_id uuid references profiles(user_id),
  publish_to_public boolean not null default false, public_label jsonb  -- {"sv":"..","en":".."}
);
create table utility_points (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references events(id) on delete cascade,
  kind text not null check (kind in ('power','water','sewage')),
  label text not null, capacity_amp int, phases smallint, zone_id uuid references site_zones(id), geom jsonb
);
create table utility_loads (
  id uuid primary key default gen_random_uuid(),
  point_id uuid not null references utility_points(id) on delete cascade,
  consumer text not null, load_amp numeric, kw numeric, source_type text, source_id uuid
);

-- ============ 8. PROGRAM ============
create table stages (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references events(id) on delete cascade,
  name text not null, zone_id uuid references site_zones(id),
  min_changeover_min int not null default 15, tech_spec jsonb not null default '{}', sort int default 0
);
create table artists (                          -- global, återanvänds mellan år
  id uuid primary key default gen_random_uuid(),
  name text not null, bio jsonb, links jsonb, agent_org_id uuid references organizations(id),
  media_id uuid, deleted_at timestamptz
);
create table bookings (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references events(id) on delete cascade,
  artist_id uuid not null references artists(id),
  status text not null default 'inquiry'
    check (status in ('inquiry','negotiating','confirmed','contracted','settled','done','cancelled')),
  fee_ore bigint,                               -- bookings.read_fees
  contract_media_id uuid, hospitality jsonb, travel jsonb,
  budget_line_id uuid references budget_lines(id), owner_id uuid references profiles(user_id)
);
create table program_slots (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references events(id) on delete cascade,
  stage_id uuid references stages(id), booking_id uuid references bookings(id),
  kind text not null default 'performance'
    check (kind in ('performance','soundcheck','changeover','ceremony','parade','prize','other')),
  title text not null, starts_at timestamptz not null, ends_at timestamptz not null,
  is_public boolean not null default false,
  status text not null default 'hold' check (status in ('hold','confirmed','cancelled')),
  during tstzrange generated always as (tstzrange(starts_at, ends_at, '[)')) stored,
  check (ends_at > starts_at),
  exclude using gist (stage_id with =, during with &&) where (status <> 'cancelled' and kind <> 'soundcheck')
);
create table rider_requirements (
  id uuid primary key default gen_random_uuid(),
  booking_id uuid not null references bookings(id) on delete cascade,
  rider_media_id uuid, category text not null, item text not null, quantity numeric default 1,
  provided_by text not null default 'production' check (provided_by in ('artist','production','rental')),
  status text not null default 'open' check (status in ('open','planned','confirmed','not_possible')),
  resource_item_id uuid references resource_items(id), power_amp numeric
);

-- ============ 9. WEBBINNEHÅLL ============
create table content_pages (
  id uuid primary key default gen_random_uuid(),
  event_id uuid references events(id) on delete cascade,     -- null = permanent sida
  kind text not null check (kind in ('page','news','faq_category','faq_item','gallery','menu','landing')),
  key text not null, parent_id uuid references content_pages(id),
  template text, sort int not null default 0,
  review_policy text not null default 'required' check (review_policy in ('required','self_publish')),
  created_by uuid references profiles(user_id), deleted_at timestamptz,
  unique (event_id, kind, key)
);

create table content_page_locales (
  id uuid primary key default gen_random_uuid(),
  page_id uuid not null references content_pages(id) on delete cascade,
  event_id uuid, locale text not null check (locale in ('sv','en')), slug text not null,
  status text not null default 'draft'
    check (status in ('draft','in_review','changes_requested','approved','scheduled','published','unpublished','archived')),
  current_version_id uuid, published_version_id uuid,
  scheduled_publish_at timestamptz, scheduled_unpublish_at timestamptz,
  is_stale boolean not null default false,                   -- källspråket ändrat efter översättning
  unique (page_id, locale),
  unique nulls not distinct (event_id, locale, slug)
);

create table content_versions (                              -- oföränderliga
  id uuid primary key default gen_random_uuid(),
  page_locale_id uuid not null references content_page_locales(id) on delete cascade,
  version_no int not null,
  kind text not null check (kind in ('autosave','manual','submitted','published','restored')),
  title text not null, summary text,
  blocks jsonb not null default '[]',                        -- [{id,type,props,children?}]
  meta jsonb not null default '{}',                          -- news: datum, bild, taggar
  seo jsonb not null default '{}',                           -- title, description, og_media_id, noindex, canonical
  schema_version int not null default 1,
  based_on_version_id uuid references content_versions(id),
  content_hash text not null,
  author_id uuid references profiles(user_id), note text,
  created_at timestamptz not null default now(),
  unique (page_locale_id, version_no)
);

create table content_reviews (
  id uuid primary key default gen_random_uuid(),
  version_id uuid not null references content_versions(id) on delete cascade,
  reviewer_id uuid not null references profiles(user_id),
  decision text not null check (decision in ('approved','changes_requested')),
  comment text, decided_at timestamptz not null default now()
);

create table content_published (                             -- ENDA tabellen anon läser (via vy)
  page_locale_id uuid primary key references content_page_locales(id) on delete cascade,
  event_id uuid, kind text not null, locale text not null, slug text not null,
  title text not null, blocks jsonb not null, meta jsonb not null, seo jsonb not null,
  version_id uuid not null, published_at timestamptz not null, batch_id uuid
);
create table publish_batches (id uuid primary key default gen_random_uuid(),
  created_by uuid, created_at timestamptz default now(), scheduled_for timestamptz, status text);
create table shared_blocks (id uuid primary key default gen_random_uuid(),
  event_id uuid, name text not null, block jsonb not null, updated_at timestamptz default now());
create table redirects (id uuid primary key default gen_random_uuid(),
  event_id uuid, from_path text not null unique, to_path text not null, code smallint not null default 301);
create table preview_tokens (token_hash text primary key, version_id uuid not null,
  expires_at timestamptz not null, created_by uuid, revoked_at timestamptz);
create table edit_locks (entity_type text, entity_id uuid, user_id uuid not null,
  expires_at timestamptz not null, primary key (entity_type, entity_id));

-- Publicera: kontroll, validering, ögonblicksbild, audit (skiss)
create function publish_page_locale(p_page_locale uuid, p_version uuid default null)
returns void language plpgsql security definer set search_path = truckmeet, public as $$
declare v_event uuid; begin
  select event_id into v_event from content_page_locales where id = p_page_locale;
  if not has_perm('content.publish', v_event) then raise exception 'saknar behörighet'; end if;
  -- 1) status måste vara approved (eller self_publish-policy), 2) validera blocks (alt-text, länkar, SEO),
  -- 3) upsert content_published, 4) uppdatera status/published_version_id, 5) audit 'publish', 6) trigga ombyggnad
end $$;

-- ============ 10. MEDIA ============
create table media_assets (
  id uuid primary key default gen_random_uuid(),
  event_id uuid references events(id), folder text, storage_path text not null,
  kind text not null check (kind in ('image','document','video','audio')),
  mime text not null, bytes bigint not null, width int, height int, sha256 text,
  alt jsonb not null default '{}',                           -- {"sv":"..","en":".."}
  is_decorative boolean not null default false,
  caption jsonb default '{}', credit text, license text, rights_until date,
  has_identifiable_people boolean not null default false, consent_note text,
  focal_x numeric, focal_y numeric, tags text[] not null default '{}',
  is_public boolean not null default false,
  uploaded_by uuid references profiles(user_id), created_at timestamptz default now(), deleted_at timestamptz
);
create table media_usages (media_id uuid references media_assets(id), entity_type text, entity_id uuid,
  primary key (media_id, entity_type, entity_id));

-- ============ 11. SAMARBETE ============
create table comments (
  id uuid primary key default gen_random_uuid(),
  event_id uuid, entity_type text not null, entity_id uuid not null, anchor text,   -- t.ex. block-id
  parent_id uuid references comments(id), author_id uuid not null references profiles(user_id),
  body jsonb not null, mentions uuid[] not null default '{}', resolved_at timestamptz, pinned boolean default false,
  edited_at timestamptz, created_at timestamptz default now(), deleted_at timestamptz
);
create index comments_entity on comments (entity_type, entity_id, created_at);
create table watchers (entity_type text, entity_id uuid, user_id uuid, primary key (entity_type, entity_id, user_id));
create table notifications (
  id uuid primary key default gen_random_uuid(), user_id uuid not null references profiles(user_id),
  event_id uuid, kind text not null, entity_type text, entity_id uuid, payload jsonb not null default '{}',
  channel_state jsonb not null default '{}', read_at timestamptz, created_at timestamptz default now()
);
create index notifications_inbox on notifications (user_id, read_at, created_at desc);
create table attachments (id uuid primary key default gen_random_uuid(),
  entity_type text not null, entity_id uuid not null, media_id uuid not null references media_assets(id));
create table saved_views (id uuid primary key default gen_random_uuid(), user_id uuid, scope text not null,
  name text not null, definition jsonb not null, shared boolean default false);
create table retro_items (id uuid primary key default gen_random_uuid(), event_id uuid not null,
  category text, text text not null, action text, carried_task_id uuid);
create table kpi_snapshots (event_id uuid, taken_on date, kpi text, value numeric, dims jsonb default '{}',
  primary key (event_id, taken_on, kpi));
create table event_copy_runs (id uuid primary key default gen_random_uuid(),
  source_event_id uuid, target_event_id uuid, options jsonb, result jsonb, run_by uuid, run_at timestamptz default now());

-- ============ 12. SÖK ============
create table search_index (
  entity_type text not null, entity_id uuid not null, event_id uuid,
  title text not null, body text, tsv tsvector, required_perm text not null, url text not null,
  updated_at timestamptz not null default now(), primary key (entity_type, entity_id)
);
create index search_tsv on search_index using gin (tsv);
create index search_trgm on search_index using gin (title gin_trgm_ops);
```

### 17.1 Migrering av befintlig data
- `barorder.planning_tasks` → `tasks` (`todo/in_progress/done` direkt; `external` → status `in_progress` + `external_org_id`; `checklist` jsonb → `checklists/items`; `priority` normal→normal), saknat `event_id` sätts till 2027 (eller aktivt event).
- `shopping_items` → `resource_items(kind='purchase')`, `store` → `vendor`.
- `users` (PIN) → `profiles` + Supabase Auth-inbjudningar (inga hash-värden migreras).
- Befintliga `news_articles`, `faq_*`, `gallery_*`, `visit_info_sections`, `history_items` → `content_pages` + första publicerade version.
- `admin_users.role` (8 värden) → `member_roles` enligt mappning i 5.3.
- Allt görs som engångsscript i migration, kontrollerat med radräkning före/efter.

---

## 18. RLS-princip

1. **Default deny.** I varje migration: `revoke all on all tables in schema truckmeet from anon, authenticated;` och beviljas explicit per tabell. RLS är **på** för alla tabeller (`alter table … enable row level security; … force …` för ägarroller), CI-test kontrollerar detta.
2. **`anon` ser bara publicerat**: `content_published`, publika vyer (`v_news`, `v_faq`, `v_program_public`, `map_pois_public`, `sponsors_published`, `v_event_public`). Vyer är `security_invoker` och byggda på publiceringstabeller, aldrig på arbetstabeller. Inga skrivrättigheter för `anon`.
3. **`authenticated` ser/ändrar bara via `has_perm`**. Mönster:
   ```sql
   alter table tasks enable row level security;
   create policy tasks_select on tasks for select to authenticated
     using (deleted_at is null and (select has_perm('tasks.read', event_id, team_id)));
   create policy tasks_insert on tasks for insert to authenticated
     with check ((select has_perm('tasks.write', event_id, team_id)) and event_is_open(event_id));
   create policy tasks_update on tasks for update to authenticated
     using ((select has_perm('tasks.write', event_id, team_id)) and event_is_open(event_id))
     with check ((select has_perm('tasks.write', event_id, team_id)));
   -- delete: mjuk radering via update; hård delete endast service_role/gallringsjobb
   ```
4. **Känsliga fält i egna tabeller/vyer**: arvoden (`bookings.fee_ore`) via vy med `bookings.read_fees`; kontaktuppgifter i `contacts` bakom `vendors.read_contacts`; telefon i `profiles` bakom `people.read_pii`. RLS kan inte begränsa kolumner, så separera.
5. **Egen-post-undantag via RPC**: `set_task_status(task_id, status)` är `security definer`, kontrollerar att anroparen är ägare/medhjälpare och ändrar endast status + loggar.
6. **Arkiverade event** är skrivskyddade via `event_is_open()` i alla `with check`/`using` för skrivning.
7. **Immutabilitet**: `content_versions`, `audit_log`, `content_reviews` saknar update/delete-policyer och har skyddstriggers.
8. **Service role bara i edge functions** (`truckmeet-publish-due`, `truckmeet-copy-event`, `truckmeet-preview`, `truckmeet-export`, `truckmeet-notify`, `truckmeet-media`). Alla kontrollerar anroparens JWT och behörighet *innan* de gör något med service role, och loggar i audit.
9. **MFA-krav** för `sensitive` permissioner kontrolleras i `has_perm` (`aal2`).
10. **Inga secrets i klienten.** Pretix-token, e-postnyckel etc. endast i edge functions.
11. **Säker första-admin:** `claim_first_admin()` ersätts av ett engångs-seed-skript/CLI-kommando som körs av driftsättaren; `VITE_ALLOW_ADMIN_SIGNUP` tas bort. Inbjudan är enda vägen in.
12. **Test:** pgTAP-matris (roll × tabell × operation) + test att `anon` inte kan läsa något utanför publiceringsvyer + test att en användare utan roll ser noll rader överallt.

---

## 19. MVP och senare

### Fas 0. Härdning och grund (blockerar allt annat)
- Stäng admin-signup och `USING (true)`-policyerna; ny baslinjemigration (D1).
- Supabase Auth i appen, ersätt PIN; `profiles`, `roles`, `permissions`, `member_roles`, `has_perm`, `teams`, `events` (ny), `audit_log` + trigger.
- Admin-skal i appen (navigation, event-väljare, `PermissionGate`), designsystem-grunder (tokens + 12 kärnkomponenter).
- CI: typecheck, lint, build, pgTAP RLS-test, axe-smoke.

### Fas 1: MVP (mål: används för att planera nästa event)
- Event: skapa, kopiera, arkivera.
- Roller/medlemmar/inbjudningar/matris.
- **Uppgifter** (lista, board, detalj, deluppgifter, checklistor, beroenden enkla, milstolpar enkla, "Mina"), **tidslinje light** (read-only Gantt med milstolpar).
- **Budget** (kategorier, poster, transaktioner, åtagande/fakturerat/betalt, godkännande enkelt).
- **Resurslista/inköp** + leverantörer enkla.
- **Webb**: sidor och nyheter + FAQ + galleri via block (MVP-blocksatsen: hero, text, bild, galleri, CTA, accordion, program/sponsor/truck-block), utkast → granskning → publicera, versionshistorik + återställ, förhandsvisning-token, `content_published`, SEO-fält, menyer enkla, mediabibliotek (alt, kredit, varianter).
- Kommentarer, @omnämnanden, notiser (i-app + push + e-post), audit-vy, papperskorg, global sök/palett.
- Dashboard "Idag" med KPI: uppgifter, budget, milstolpar, innehåll (+ biljetter/sponsorer/bemanning när respektive förslag levererat läsmodell).
- Mobil: Idag, Uppgifter, Notiser, Sök, godkänna publicering, checklistor.

### Fas 2
Program/scenschema/bokningar/riders/konflikter/körschema; karta/zoner/objekt/el-vatten; tillstånd; riskregister; schemalagd publicering + utgåvor; engelska/översättningsvy; menyredigerare med trädstöd; redirects; förrendering av sajten (D3); sparade vyer delade; veckosammanfattning; importer (CSV).

### Fas 3
Full Gantt (dra, beroendepilar, kritisk linje, konsekvensanalys); rapportbyggare + PDF/eventbok; offline för checklistor; leveranser/logistik; mallbibliotek; avancerade KPI och årsjämförelser; webhooks/integrationer (kalender, Slack/Teams); möten/beslutslogg; nyhetsbrev; automatiseringsregler ("när tillstånd beviljas, skapa uppgift"); sök över bilagor.

### Medvetet utanför
Egen bokföring/betalning, kundtjänst-/ärendesystem, fri formulärbyggare, avancerad AI (kan senare erbjuda textförslag, sammanfattning av veckan, men inget beslutsfattande).

---

## 20. Risker

| # | Risk | Sannolikhet/Konsekvens | Åtgärd |
|---|---|---|---|
| R1 | **Scope creep** (för många moduler, för lite användning) | Hög / Hög | Fas-gränser, "tunn först", varje modul måste ha en verklig användare/uppgift 2027 innan nästa påbörjas; mät användning |
| R2 | **Behörighetshål** (felaktig RLS, publicerat läckande utkast) | Medel / Hög | Default deny, pgTAP-matris i CI, publicerat som separat tabell, granskning av alla policyer, penetrationstest före lansering |
| R3 | **Bus factor**, få utvecklare/agenter | Hög / Hög | Små moduler med samma mönster, dokumenterat i AGENTS.md, generator för CRUD-moduler (mall), tester |
| R4 | **Auth-bytet bryter eventdagens personalflöde** | Medel / Hög | Parallell testperiod, kioskläge/QR-inloggning, reservrutin (teamledare kan låsa upp), genomkörning före event |
| R5 | **Publiceringsolycka** (fel sida live) | Medel / Medel | Fyra-ögon, förhandsvisning, utgåvor, ett klick återställ, audit, schemalagd publicering med varning |
| R6 | **SEO och SPA** | Hög / Medel | Förrendering (D3) i Fas 2; tills dess meta/OG via edge function och sitemap |
| R7 | **RLS-prestanda** med `has_perm` överallt | Medel / Medel | `(select …)`-wrapper, index, mätning på realistisk data, cache av rollmängd i JWT-claim som optimering vid behov |
| R8 | **Migrering från barorder** (data, användare) | Medel / Medel | Engångsscript, torrkörning, radkontroll, behåll backup; inget i drift minskar risk |
| R9 | **Två kodbaser/versioner** (React 18/19, två migrationsmappar) | Hög / Medel | D1; gemensamt paket för blockscheman/typer (workspace eller genererad npm-paket); uppgradera appen till React 19 när lämpligt |
| R10 | **GDPR** (kontaktuppgifter, foton, funktionärer) | Medel / Hög | Dataminimering, PII-behörigheter, gallring, samtyckesflaggor på media, audit av export, ingen personnummerlagring, registerförteckning |
| R11 | **Gantt/karta blir tidstjuvar** | Hög / Medel | Fas 2-3, tabellalternativ först, använd beprövade bibliotek för karta, egen enkel Gantt |
| R12 | **Notisbrus** (användare stänger av allt) | Medel / Medel | Gruppering, tysta timmar, sammanfattningar, bra standardval |
| R13 | **Dålig tillgänglighet** på dra-och-släpp/kartor | Medel / Medel | Tangentbordsalternativ som krav i "definition av klart", axe i CI, manuell test |
| R14 | **Blockschema-drift** mellan admin och webb | Medel / Hög | Versionerat schema, okänd blocktyp ignoreras, kontrakttest i CI mot webbens renderare |
| R15 | **Överpermissiva roller i praktiken** (alla blir Ägare) | Medel / Hög | Tydliga rollbeskrivningar, "minsta rimliga", utgångsdatum, kvartalsvis behörighetsgranskning (rapport) |
| R16 | **Realtime/Supabase-kostnad och begränsningar** | Låg / Medel | Begränsad realtime, paginering, övervaka användning |

---

## 21. Prioriterad uppgiftslista för kodagenter

Konventioner för alla uppgifter: en branch per uppgift, små commits, svenska UI-texter, inga secrets, nya timestampade migrationer, `typecheck/lint/build` gröna, a11y-krav enligt avsnitt 15. **Storlek:** S ≤ 0,5 dag, M 1-2 dagar, L 3-5 dagar. Spår: **P** plattform, **E** planering/ekonomi, **W** webb, **G** program/plats.

### Fas 0, i ordning
| ID | Uppgift | Beroende | Klart när | Storlek |
|---|---|---|---|---|
| P-01 | Besluta D1 (migrationsägare) och skapa ny **baslinjemigration** av `truckmeet` (events, profiles, roles, permissions, role_permissions, member_roles, teams, audit_log) | - | Migration kör rent på tom databas; gamla `USING (true)`-policyer borta | M |
| P-02 | **Stäng admin-signup**: ta bort `VITE_ALLOW_ADMIN_SIGNUP` och `claim_first_admin`; seed-skript för första Ägare; inbjudningsflöde (edge function) | P-01 | Ingen väg att bli admin utan inbjudan; test bevisar det | M |
| P-03 | `has_perm`, `event_is_open`, seed av permissionkatalog (5.2) och systemroller (5.3) | P-01 | pgTAP: matris roll × permission | M |
| P-04 | **pgTAP-RLS-testramverk** i CI (inkl. "alla tabeller har RLS", "anon skriver aldrig") | P-03 | CI-jobb rött vid avvikelse | M |
| P-05 | `audit_row()`-trigger + audit-vy (lista, filter, export CSV) | P-01 | Ändring på kopplad tabell loggas med diff; UPDATE/DELETE på logg nekas | M |
| P-06 | Supabase Auth i appen (e-post + engångskod/magisk länk, MFA för känsliga roller); **ersätt PIN/SHA-256**; samordna med funktionärsförslaget om kioskinloggning | P-02 | Inget lösenord/PIN-hash jämförs i klienten | L |
| P-07 | **Designsystem v0**: tokens, Tailwind-preset, `AppShell`, `SidebarNav`, `Topbar`, `PageHeader`, `Drawer`, `Modal`, `DataTable`, `FilterBar`, `StatusBadge`, `EmptyState`, `Toast`, `ConfirmDialog`, `PermissionGate`/`useCan`; Storybook + axe | - | Alla komponenter har stories och a11y-test | L |
| P-08 | Admin-skal i appen: routes `/e/:year/...`, event-väljare, behörighetsstyrd meny, Drift/Admin-läge; dela upp `AdminPanel.tsx` i feature-moduler utan funktionsförlust | P-03, P-07 | Befintliga drifttabbar fungerar i nya skalet | L |

### Fas 1, MVP
| ID | Uppgift | Beroende | Klart när | Storlek |
|---|---|---|---|---|
| P-10 | Roller/medlemmar/matris/inbjudningar (vy 9) + "visa som" + rolländringsaudit | P-03, P-07 | Ägare kan bjuda in, tilldela, förlänga, återkalla; ändringar loggas | L |
| P-11 | Event: lista/skapa/status/aktivera publikt + **kopiera event** (RPC `copy_event`, dry run, `event_copy_runs`) + arkivera (skrivskydd) | P-03 | Kopia av fixture-event ger förväntade antal; arkiv blockerar skrivning | L |
| E-01 | Tabeller `tasks`, `task_assignees`, `task_dependencies` (cykelskydd), `checklists/items`, `milestones` + RLS + audit | P-03 | pgTAP-tester gröna | M |
| E-02 | **Uppgiftsvyer**: lista, board, kalender, detaljpanel, snabbinmatning, bulkåtgärder, sparade vyer (`saved_views`) | E-01, P-07 | Vy 2 enligt wireframe; tangentbordsnavigering | L |
| E-03 | Migrera `planning_tasks`/`shopping_items` från barorder (engångsscript) | E-01, E-07 | Radräkning före/efter stämmer | M |
| E-04 | **Tidslinje light**: read-only Gantt (SVG) med milstolpar, beroendepilar, tabellvy | E-01 | Vy 3 (utan dra), tabellalternativ finns | M |
| E-05 | **Budget**: tabeller + `v_budget_line_status`, vy 4, transaktioner med bilaga, `approval_rules`, varningar, CSV-export | P-03 | Planerat/åtaget/fakturerat/betalt stämmer mot testdata | L |
| E-06 | `organizations`/`contacts` + leverantörsvy (PII-rättighet) | P-03 | Kontakt syns bara med `vendors.read_contacts` | M |
| E-07 | `resource_items` + inköpslista + **inköpsrunda mobil** (kamera → kvitto → budgetpost) | E-05, E-06 | Köp i butik skapar budgettransaktion | M |
| C-01 | `comments`, `watchers`, `notifications`, `attachments` + `CommentThread`, `MentionInput`, notiscenter, bevakning | P-07 | @omnämnande ger notis; ingen notis till avsändaren | L |
| C-02 | Notiskanaler: push (återanvänd barorder-infrastruktur), e-post (edge function `truckmeet-notify`), inställningar per användare | C-01 | Kanalval respekteras; gruppering av kommentarer | M |
| C-03 | **Global sök + kommandopalett** (`search_index`, triggers, RLS via `required_perm`) | P-03, P-07 | Cmd+K hittar uppgift/sida/leverantör utan att läcka obehörigt | L |
| W-01 | Tabeller `content_pages`, `content_page_locales`, `content_versions`, `content_reviews`, `content_published`, `shared_blocks`, `preview_tokens`, `redirects`, `edit_locks` + RLS | P-03 | pgTAP: anon läser endast `content_published` | M |
| W-02 | **Blockschema (zod) + gemensamt paket** för typer/renderare; blockbibliotek MVP (hero, text, bild, galleri, CTA, accordion, program/sponsor/truck-block) | W-01 | Webben renderar block från `content_published`; kontrakttest | L |
| W-03 | **Sidredigerare** (vy 6): blockredigering, Tiptap, autospara, förhandsvisning, kvalitetskontroller, presence/lås | W-02, P-07 | Redigera → autospara → förhandsvisa fungerar; WCAG-test | L |
| W-04 | **Publiceringsflöde**: `publish_page_locale`, inskick/granskning/godkänn, fyra-ögon-policy, versionshistorik + diff + återställ, preview-token edge function, publiceringskö (vy 7) | W-03, P-05 | Hela kedjan Utkast→Publicerad med audit; återställ fungerar | L |
| W-05 | Nyheter, FAQ, galleri som innehållstyper + publika vyer (`v_news`, `v_faq`) och uppdatera webbens hooks (`useNews` m.fl.) att läsa dem | W-04 | Webben visar innehåll enbart från publicerade vyer | L |
| W-06 | **Mediabibliotek**: uppladdning, metadata (alt/kredit/rättigheter), varianter/srcset, användningsspårning, radering blockerad, EXIF-rensning | P-03 | Publik bild utan alt kan inte publiceras | L |
| W-07 | Migrera befintligt webbinnehåll (nyheter, FAQ, galleri, besöksinfo, historik) → content-modellen | W-05, W-06 | Samma innehåll syns på sajten som före migreringen | M |
| W-08 | Menyer (enkel lista) + SEO-fält + sitemap-generering | W-04 | Meny styrs av CMS; sitemap skapas vid publicering | M |
| I-01 | **Dashboard "Idag"** (vy 1) med KPI för uppgifter/budget/milstolpar/innehåll; `kpi_snapshots` dagligt jobb; läsgränssnitt för biljett/sponsor/bemanning-KPI (stubbar tills förslagen levererat) | E-01, E-05, W-04 | Widgetar per roll; definitioner i tooltip | L |
| P-12 | Papperskorg + ångra-toast + mjuk radering genomgående | E-01, W-01 | Radera → ångra 10 s → papperskorg 30 dagar | M |
| P-13 | Mobilskal: bottenflikar, mobila kortlistor, godkänn publicering, checklistor, Eventläge-skelett | P-08, E-02 | Kärnflöden fungerar på 375 px | M |
| P-14 | A11y-/prestandagrindar i CI: axe på nyckelvyer, bundle-budget, Lighthouse på publika sidor | P-07 | CI rött vid överträdelse | M |

### Fas 2
| ID | Uppgift | Beroende | Storlek |
|---|---|---|---|
| G-01 | Program: `stages`, `artists`, `bookings`, `program_slots` (exklusionsregel), `rider_requirements`, `v_program_conflicts` + RLS (arvoden skyddade) | P-03 | L |
| G-02 | **Scenschema** (vy 5) med dra + tangentbordsflytt, konfliktpanel, publik flagga, ICS | G-01 | L |
| G-03 | Artist- och bokningsvyer, rider-kravlista, behovssammanställning → resurser, arvode → budgetåtagande | G-01, E-05, E-07 | L |
| G-04 | Körschema + utskrift/PDF | G-02 | M |
| G-05 | Karta: `site_maps`, `site_zones`, objekt, lager, redigering (MapLibre), versionsstämpel, publicera-till-publik, PDF A3 | P-03 | L |
| G-06 | El/vatten: `utility_points/loads`, belastningsvy, koppling till rider/zon | G-05 | M |
| E-10 | Tillstånd: `permit_types`, `permits`, ledtider, statusrad, uppgiftsgenerering, myndighetsmapp-PDF | E-01, E-06 | M |
| E-11 | Riskregister + värmekarta + granskning vid kopiering | E-01 | M |
| E-12 | Checklistmallar + eventdagsvyer (mobil), avvikelse → uppgift | E-01, P-13 | M |
| W-10 | **Schemalagd publicering** (`truckmeet-publish-due` + pg_cron), utgåvor (`publish_batches`), ångra utgåva | W-04 | M |
| W-11 | **Engelska**: språkposter, översättningsvy, föråldrad-flagga, hreflang, fallback | W-03 | L |
| W-12 | **Förrendering/SSG** av publika sidor vid publicering (D3), OG-bilder, strukturerad data | W-04 | L |
| W-13 | Menyträd-redigerare, redirects-automatik, länkkontroll | W-08 | M |
| C-10 | Veckosammanfattning, tysta timmar, delade sparade vyer, CSV-import (uppgifter/leverantörer/budget) | C-02, E-02 | M |

### Fas 3
Full Gantt med dra och konsekvensanalys (E-20, L) · Rapportbyggare + PDF/eventbok + schemalagda rapporter (I-10, L) · Offline-checklistor (P-20, L) · Logistik/leveranser (E-21, M) · Retrospektiv + årsjämförelse (I-11, M) · Automationsregler/webhooks (P-21, L) · Möten/beslutslogg (E-22, M) · Nyhetsbrev (W-20, M) · Sök över bilagor (C-20, M).

### Rekommenderad parallellisering
- **Spår P** (P-01…P-08) måste vara klart först, delvis parallellt (P-07 designsystem kan börja direkt).
- Därefter kan **E** (planering/ekonomi), **W** (webb) och **C** (samarbete/sök) köras av olika agenter samtidigt; de delar bara `has_perm`, `audit`, komponentbiblioteket och `entity_links`.
- Varje agent levererar: migration + RLS-test + UI + a11y-test + uppdaterad rad i AGENTS.md.

---

## 22. Öppna frågor till beslut

1. **D1/D3:** godkänns att admin-appens repo äger schemat, och att publika sidor förrenderas vid publicering?
2. Vilka personer/roller finns *faktiskt* (antal Ägare, redaktörer, ekonomiansvarig)? Räcker rollsetet i 5.3 eller behövs färre i start?
3. Ska engelska vara obligatoriskt för vissa sidor (besöksinfo, biljetter) eller helt valfritt?
4. Hur stor del av ekonomin ska finnas i systemet (bara budget/utfall enligt förslaget, eller även betalflöden)? Rekommendation: bara budget/utfall.
5. Vilka tillstånd/myndigheter är *faktiskt* aktuella för Åseda (listan i 7.9 ska verifieras med kommunen/polisen/räddningstjänsten innan den seedas)?
6. Gallringsregler för personuppgifter (förslag 24 månader) och vem är personuppgiftsansvarig (föreningen)?
7. Ska externa parter (artistbokare, leverantörer) ha en begränsad inloggning ("portal") eller räcker mejl/PDF i första versionen? Rekommendation: mejl/PDF först, `Extern`-rollen byggs men används sparsamt.
8. Sökord för dashboardens mål: vilka biljett- och sponsormål gäller 2027 (mäts i `events.settings`/budget)?
