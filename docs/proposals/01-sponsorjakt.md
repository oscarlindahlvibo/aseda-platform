# Förslag 01: Sponsorjakt, från första lead till klar sponsor

Status: förslag för beslut. Författare: produkt- och systemarkitekt. Datum: 2026-12-07.
Omfattning: sponsormodulen i Appen (personal.asedatruckmeet.se, repo `barorder`) mot den gemensamma Supabase-databasen, samt den lilla ändring som krävs på hemsidan.

## Sammanfattning (läs detta först)

1. Sponsorjakt blir en egen CRM-modul i Appen (den enda administrationen). Hemsidan får bara en smal publik läsvy, `public_sponsors`; ingen CRM-data kan nå `anon`.
2. Dagens `sponsors` (en rad per logotyp, 5 nivåer, publik läsning av alla kolumner, alla inloggade får skriva) ersätts av: organisation, kontakt, deal (en per organisation och event), paket, offert, avtal, faktura, leverabel.
3. Pipelinen har 6 aktiva stadier plus förlorad och vilande. Efter vinst följer leverans, avtal och betalning i egna statusfält, så att en sponsor kan vara vunnen men ändå sakna logotyp eller betalning.
4. Varje deal måste ha en ansvarig och ett nästa steg med datum. Det är den viktigaste regeln mot att leads dör. Uppföljningar blir uppgifter i "Min dag" och på dashboarden, med dagliga push/e-post-sammanställningar.
5. Paket är data, inte kod: förmånskatalog, paketmatris, ytinventarie (så att samma banner inte säljs två gånger) och tillägg. Offerter är oföränderliga versioner med eget godkännande; e-signering kommer senare.
6. Bokföring: Appen är inte bokföringssystem. Den producerar ett "faktureringsunderlag" och tar emot status tillbaka, via adapter: CSV i MVP, API i fas 2.
7. Leverabler (logotyp, text, banner, kontaktperson, biljettmottagare) skapas automatiskt från paketet vid vinst och spåras med frist och påminnelser. Godkänd logotyp publiceras automatiskt på hemsidan.
8. GDPR: föreningen är personuppgiftsansvarig, berättigat intresse för B2B-kontakter, spärrlista, källa och verifieringsdatum per kontakt, gallring efter 24 månader utan aktivitet, audit-logg.
9. Import: 62 befintliga sponsorer (1 huvud, 1 platina, 36 guld, 18 silver, 6 brons) från `data/legacy-sponsors.json` plus tidigare år via CSV-mall, med dubblettkontroll och återställningsbar importbatch.
10. MVP (fas 1) räcker för att köra jakten inför 2027: register, pipeline, logg, uppföljning, paket, offert, manuell fakturastatus, leverabler, dashboard, import, roller. Fas 2 ger sponsorportal, offertlänk, e-post, bokföringsadapter, Pretix-vouchers. Fas 3 ger rapport/ROI och poängsättning.
11. Arbetsordning: 33 uppgifter (SP-00 till SP-32) som en kodagent kan ta var för sig, i avsnitt 21. Hård förutsättning: gemensam auth (Supabase Auth + rollmodell) och en samlad migrationskedja.
12. Sex beslut behövs från ägaren innan bygget (avsnitt 20): målbelopp, prislista, momsstatus, bokföringssystem, eventdatum, vilka som säljer.

---

## 1. Utgångsläge (vad koden faktiskt visar)

Läst i `Asedatruckmeet` och `barorder`:

- `supabase/migrations/20260817000000_bolt_cms_sponsors_artists.sql`: tabell `sponsors(name, description, logo_url, website_url, tier text CHECK in main/platinum/gold/silver/bronze, display_order, is_active)`. RLS: `SELECT` för `anon`, och `INSERT/UPDATE/DELETE` för **alla** `authenticated` (kommentaren säger uttryckligen "any signed-in user is an admin"). Det går inte att bygga CRM-data på det: kontaktpersoner och priser skulle bli publikt läsbara eller skrivbara av vem som helst som loggar in.
- `src/pages/AdminSponsorsPage.tsx`: formulär med namn, beskrivning, logotyp (uppladdning till publik bucket `truckmeet-media`), webbadress, nivå, ordning, aktiv. Ingen ansvarig, ingen historik, inget event-år, ingen kontakt, inga belopp.
- `src/hooks/useSponsors.ts`: läser `sponsors`, faller tillbaka på `data/legacy-sponsors.json` om tabellen är tom. `groupSponsorsByTier` och `SponsorsPage` är hårdkodade till de fem nivåerna.
- `20260815000000_truckmeet_foundation.sql` innehåller en äldre Prisma-modell (`Partner`, `PartnerTier`, `Event`, PascalCase) som överlappar de nyare Bolt-tabellerna (`events`, `sponsors`, snake_case). Vilken som lever i den faktiska databasen måste verifieras innan migrationerna skrivs (se risk R1). Detta förslag utgår från Bolt-tabellerna (`events.id uuid`, `events.year`) och betraktar Prisma-tabellerna som legacy.
- `20260817000003_first_admin_setup.sql`: `admin_users(user_id, role)` med textroller (`SUPER_ADMIN`, `EVENT_ADMIN`, `CONTENT_EDITOR`, ...) och `claim_first_admin()`. Bra bas, men saknar sponsorroller.
- Importdatan: `data/legacy-sponsors.json` har 62 sponsorer (Huvudpartner 1, Platinapartner 1, Guldpartner 36, Silverpartner 18, Bronspartner 6), logotyper som webp i `public/imported-sponsors/`. Datakvaliteten är dålig på två ställen som importen måste fånga: Uppvidinge Kommun har `websiteUrl: http://dekaltrim.nu` (fel organisations webbplats) och JSC Koncernens beskrivning innehåller ett inklistrat stycke om Uppvidinge Kommun. Det motiverar en granskningsbar import, inte en blind.
- `barorder`: egen PIN-inloggning i tabellen `users` (osaltad SHA-256 i klienten), anon-policyer typ "Allow anon insert planning_tasks". `planning_tasks` har titel, ansvarig, förfallodatum, checklista (jsonb). Inget av detta får kopieras in i sponsormodulen. Push finns redan (`push_subscriptions`, `native_push_tokens`) och återanvänds för påminnelser.

Slutsats: sponsorjakt är i praktiken en ny domän. Den bygger på en riktig rollmodell, och den publika sidan blir en projektion av CRM-data.

## 2. Designprinciper och beslut (med motivering)

| Beslut | Motivering |
|---|---|
| CRM-data bor i schema `truckmeet`, tabeller utan prefix, men **inget** är läsbart för `anon`. Hemsidan läser bara vyn `public_sponsors`. | Dagens mönster (publik läsning av basetabellen) läcker allt som läggs till senare. Vy med utvalda kolumner är billigt och säkert. |
| Tre nivåer av objekt: **organisation** (företaget, lever över år) – **deal** (ett års sponsorskap/jakt) – **offert/avtal/faktura/leverabler** (hänger på dealen). | Förnyelse, historik och "vad betalade de 2025" kräver att företaget och årets affär skiljs åt. En flat `sponsors`-tabell klarar inte det. |
| Sälj-stadium, leveransstatus, avtalsstatus och betalstatus är **separata fält**. | Att trycka in "vunnen men saknar logotyp, fakturan obetald" i en enda pipeline ger 15 stadier och ingen läser dem. |
| Belopp lagras som heltal i öre (`bigint`), exkl. moms, med momssats per rad. | Inga flyttalsfel; momsstatus för föreningen är oklar och ska kunna ändras utan datamigrering. |
| Offerter är oföränderliga versioner (snapshot jsonb). | Man måste kunna visa exakt vad sponsorn godkände, även om paketet ändras senare. |
| Paket, förmåner, leverabeltyper och mallar är rader i tabeller, inte enum eller kod. Stabila tillstånd (stadier, statusar) är enum. | Föreningen ändrar paket varje år; stadier ändras sällan och driver logik. |
| Nästa steg + datum är obligatoriskt på öppna deals (valideras i databasen, inte bara i UI). | Dyraste felet i volontärdriven sponsorjakt är att ingen vet vem som ska göra vad härnäst. |
| Appen skickar inte bokföring; den exporterar underlag och läser tillbaka betalstatus via adapter. | Bokföringslagen och momsfrågor ska ligga i ett riktigt bokföringssystem; gränssnittet ska vara utbytbart. |
| Offentliga flöden (offertlänk, sponsorportal, inkommande formulär) går via Edge Functions med hashade engångstoken, aldrig via direkta tabellrättigheter. | Auktorisering sker i RLS/Edge Functions (AGENTS.md); inga personuppgifter i URL:er. |
| Egen tabell `sponsor_tasks`, inte `planning_tasks`. | Andra livscykel (autogenererade, snooze, regelnyckel), andra behörigheter (säljare ska inte se hela eventplaneringen). En vy kan senare slå ihop dem i "Min dag". |

## 3. Roller och behörigheter

Roller i `truckmeet.staff_members.roles` (enum `staff_role`). Ersätter `admin_users` och Appens PIN-`users` när auth slås ihop; sponsorroller läggs till, övriga moduler (bar, kök, schema) får sina egna.

| Roll | Vem | Får |
|---|---|---|
| `super_admin` | 1-2 personer | Allt, inkl. roller, gallring, import-rollback. |
| `sponsor_manager` | sponsoransvarig | Läsa/skriva allt i sponsormodulen, godkänna offerter över gräns eller med rabatt, ändra paket, fördela/överlåta deals, se kontaktdata. Ej fakturadetaljer att ändra. |
| `sponsor_sales` | säljare (volontärer) | Läsa alla organisationer och deals (transparens förhindrar dubbelkontakt), skriva egna och ägarlösa deals, logga aktiviteter, skapa offertutkast. Ej andras belopp i faktura, ej gallring. |
| `finance` | kassör/ekonomi | Fakturor, betalningar, export, exportlogg. Läsa deals och kontakter för fakturering. Ej kontaktanteckningar/aktivitetslogg. |
| `content_editor` | webb/kommunikation | Granska och godkänna leverabler (logotyp, text), publicera. Ej belopp. |
| `board_viewer` | styrelse | Endast dashboard (aggregat via vy), inga personuppgifter. |
| `volunteer` | alla i Appen | Endast `INSERT` av "Tipsa en lead" (egen tabell `lead_tips`), läsa sina egna tips. |

RLS-princip:
- Hjälpfunktion `truckmeet.has_role(variadic text[])` (SECURITY DEFINER, STABLE, `search_path` låst) läser `staff_members`. Inga policyer med `using (true)` för `authenticated`, och **inga anon-policyer** på CRM-tabeller.
- Läsning: roll-lista per tabell. Skrivning: `sponsor_manager`/`super_admin` överallt; `sponsor_sales` där `owner_id = auth.uid()` eller `owner_id is null`.
- Kolumnkänsligt (fakturor, aggregat till styrelse) löses med separata tabeller/vyer, inte kolumnrättigheter.
- Alla CRM-tabeller har en audit-trigger till `sponsor_audit_log` (vem, när, tabell, rad-id, old/new jsonb). Loggen är skrivskyddad för alla utom `super_admin`.
- Test: pgTAP/SQL-tester som loggar in som varje roll och verifierar att `anon` får 0 rader från alla tabeller utom de två vyerna.

## 4. Lead-källor och prospektering

### 4.1 Källor (enum `lead_source_kind`)

| Källa | Hur den kommer in | Kommentar |
|---|---|---|
| `renewal` | Auto: alla sponsorer från föregående event får en ny deal i stadium `contacted` (förnyelse) efter eventet | Billigaste och viktigaste källan. 62 finns redan. |
| `referral` | Sponsorer/medlemmar tipsar om grannar och leverantörer | "Be varje sponsor om två namn" är en uppgift i onboardingen. |
| `volunteer_tip` | "Tipsa en lead" i Appen (20 sekunder, mobil) | Tipset hamnar i inkorg hos sponsoransvarig; konverteras till organisation+deal med ett klick. |
| `inbound_form` | Sponsorintresse-formulär på hemsidan (fas 2) | Går via Edge Function med honeypot/captcha; ingen direktskrivning mot tabeller. |
| `event_onsite` | Kontakter som görs på själva eventet (utställare, besökande företag) | Snabb-lägg-till i Appen. |
| `exhibitor_employer` | Företag bakom utställande lastbilar/åkerier | Passar åkerier, däck-, verkstads-, tillbehörs-, drivmedels-, försäkringsbolag. |
| `outbound_research` | Egen research: lokala företag i Uppvidinge/Växjö/Nybro/Lessebo/Vetlanda m.fl., branschlistor, andra evenemangs sponsorsidor | Manuell inmatning eller CSV; **ingen skrapning** (användarvillkor och GDPR). |
| `partner_network` | Kommun, näringslivsråd, företagarföreningar, Pretix-/leverantörsnätverk | |
| `import` | Importerad historik | |

### 4.2 Prospektering i praktiken

- **Prospektlistor**: sparade filter över organisationer (bransch, ort, storlek, tidigare kontakt, ej kontaktad senaste 12 mån). Fas 3 kan lägga poängsättning; i MVP räcker filter + fritt valda taggar.
- **Kvalificering** (lätt BANT): fem ja/nej-fält på dealen (`qualification jsonb`): branschpassning, lokal/regional koppling, budgetindikation, beslutsfattare identifierad, rimlig tid. Siffran 0-5 visas på kortet och används i prognosen (se avsnitt 11).
- **Veckosprint**: dashboarden visar "Veckans 10": de 10 leads som bäst matchar kriterierna och inte kontaktats (filter, inte AI). Syftet är en rytm för volontärer, inte automatisering.
- **Dubblettskydd**: vid skapande kollas organisationsnummer (Luhn-validerat), normaliserat namn och domän. Träff visar "Redan kontaktad av Anna, 3 veckor sedan" innan man kan gå vidare. Detta förhindrar den vanligaste röran i småstadssponsring.
- **Säsongskalender** (relativt eventdatum E, hämtas från `events.start_date`): E-12 till E-10 mån förnyelsesamtal med förra årets sponsorer; E-10 till E-6 nyförsäljning; E-6 paketen låsta, offerter ut; E-3 sista avtalsdatum, leveranspåminnelser börjar; E-6 veckor logotyper klara för tryck; E-2 veckor banners producerade; efter E: tack, rapport, förnyelsedeals skapas.

## 5. Pipeline och stadier

### 5.1 Sälj-stadier (enum `deal_stage`)

| Stadium | Betyder | Utgångskrav (valideras) | Standardsannolikhet nyförsäljning / förnyelse |
|---|---|---|---|
| `lead` | Identifierad, ej kontaktad | organisation + ansvarig | 5 % / 40 % |
| `contacted` | Kontakt tagen, väntar svar | minst en aktivitet + nästa steg | 10 % / 50 % |
| `dialogue` | Intresse bekräftat, möte/samtal | kontaktperson med e-post, kvalificering ifylld | 30 % / 65 % |
| `offer_sent` | Offert skickad | skickad offertversion | 50 % / 75 % |
| `negotiation` | Dialog om innehåll/pris | öppen offert + nästa steg | 70 % / 85 % |
| `won` | Offert godkänd/avtal signerat | godkänd offert (eller manuellt bevis uppladdat) | 100 % |
| `lost` | Förlorad | `lost_reason` obligatorisk, ev. "återkom datum" | 0 % |
| `on_hold` | Vilande, tas upp senare | `resume_on` datum obligatoriskt | 0 % (ej i prognos) |

Sannolikheter ligger i tabellen `stage_config(stage, is_renewal, probability, stale_after_days)` och är redigerbara av sponsoransvarig. Procentsatserna ovan är startvärden; de ska kalibreras mot förra årets utfall när importen visat det.

### 5.2 Efter vinst: parallella spår

- `fulfilment_status` (enum): `not_started`, `onboarding`, `awaiting_assets`, `ready`, `live`, `delivered`, `reported`.
- `agreements.status`: `draft`, `sent`, `signed`, `void`.
- `invoices.status`: se avsnitt 9.
- Dealkortet visar fyra små statusindikatorer: Sälj / Avtal / Leverans / Betalning, så att ingen behöver tolka ett sammansatt stadium.

### 5.3 Regler

- Stadiebyte skapar rad i `deal_stage_history` (för konvertering och ledtid) och en systemaktivitet.
- Framåtflytt kräver utgångskraven ovan. Bakåtflytt är tillåtet men loggas.
- `lost` kräver `lost_reason` (enum: `price`, `no_budget`, `timing`, `chose_other_event`, `no_response`, `not_a_fit`, `internal_policy`, `other`). Kompletteras med fritext, men varning mot persondata i fritext.
- En deal per organisation och event i öppna stadier (partiellt unikt index). Organisationen kan ha deals över flera år.
- `kind` på dealen: `cash`, `in_kind` (varor/tjänster mot motprestation), `mixed`, `grant` (bidrag, t.ex. kommunalt, utan motprestation). Det behövs eftersom lokala sponsorer ofta ger varor eller tjänster, och kommuner skiljer ofta på sponsring och bidrag.

## 6. Ansvarig, kontaktlogg, uppföljning

**Ansvarig**: `deals.owner_id` (en person). Ägarlösa deals visas i en inkorg hos sponsoransvarig. Funktionen "Överlåt alla deals från X till Y" finns från start (nyckelpersonsrisk). Organisationen kan ha en separat `relationship_owner_id` (vem som känner dem).

**Kontaktlogg** (`sponsor_activities`): typ (samtal, e-post ut/in, möte, SMS, anteckning, system), riktning, kontakt, sammanfattning, utfall (`reached`, `no_answer`, `left_message`, `positive`, `negative`), tidsstämpel. Regler:
- Att spara en aktivitet på en öppen deal öppnar dialogen "Nästa steg": text + datum, eller "Stäng deal". Utan det går det inte att spara (UI) och `deals.next_step_due` kan inte vara tomt vid öppet stadium (CHECK + trigger).
- `deals.last_activity_at` uppdateras av trigger. Det är grunden för "släpar".

**Uppföljningar** (`sponsor_tasks`): typ (`followup`, `send_offer`, `send_agreement`, `chase_assets`, `invoice`, `renewal`, `other`), förfallodatum, ansvarig, `snoozed_until`, `done_at`, `auto_generated`, `rule_key`. Vyer:
- **Min dag**: försenade, idag, kommande 7 dagar, snoozade. En knapp: "Klar + logga + nästa steg".
- **Släpar** (dashboard och egen vy): (a) uppgifter försenade; (b) öppna deals utan aktivitet i `stale_after_days` (förslag lead 14, contacted 10, dialogue 14, offer_sent 7, negotiation 7); (c) offerter skickade utan svar efter 7 dagar; (d) avtal ej signerade efter 7 dagar; (e) leverabler efter frist.
- Påminnelser: daglig sammanställning 07:00 per person (e-post och push via befintlig push-infrastruktur) + push direkt vid tilldelning.

## 7. Paket, nivåer och motprestationer

### 7.1 Modell

- `packages` (per event): namn, `public_tier` (enum `main|platinum|gold|silver|bronze`, behåller dagens fem så att hemsidans `SponsorTier` och `SponsorsPage` inte behöver skrivas om), pris (öre), maxantal (t.ex. 1 huvudpartner), `rank`, `is_public_listing`, `description`, bokföringskonto-hint och momskod (ifylls av ekonomi).
- `benefit_catalog`: återanvändbara motprestationer. Fält: `key`, namn, kategori (`digital`, `physical`, `hospitality`, `exposure_event`, `exclusivity`, `other`), `delivery_kind` (`asset_upload`, `physical_production`, `ticket_allocation`, `manual_task`, `none`), `deliverable_type_keys` (vilka leverabler som krävs), enhet.
- `package_benefits(package_id, benefit_id, quantity, notes)`: paketmatrisen.
- `placements`: **ytinventarie per event**: namngivna ytor med kapacitet och exklusivitet (t.ex. "Scen, banner vänster", "Staket entré, banner 1-6", "Skärmloop", "Programblad helsida"). `deal_items` kan reservera en yta; databasen nekar överbokning (exklusionsregel/trigger). Kan i fas 3 kopplas till karta (`mapPoiId`).
- `deal_items`: vad dealen faktiskt innehåller: paketets förmåner kopierade vid val, plus tillägg och avvikelser, pris per rad (rabatt som egen rad med orsak).

### 7.2 Förslag på paketmatris (utgångspunkt att diskutera; antal och priser är platshållare)

| Motprestation | Huvud | Platina | Guld | Silver | Brons |
|---|---|---|---|---|---|
| Pris exkl. moms | [beslutas] | [beslutas] | [beslutas] | [beslutas] | [beslutas] |
| Max antal | 1 | 2-3 | 10 | 20 | obegr. |
| Logotyp på hemsidan | stor, startsida + partnersida | stor, partnersida | medel, partnersida | liten | namn + länk |
| Egen partnerpresentation (text) | helsida | halvsida | kort | , | , |
| Länk till egen webbplats | ja | ja | ja | ja | ja |
| Omnämnande i nyhetsbrev/sociala medier | 3 | 2 | 1 | , | , |
| Logotyp på biljettsida/bekräftelsemejl | ja | ja | , | , | , |
| Scenbanner (antal) | 2 + namnrätt | 2 | 1 | , | , |
| Staketbanner (antal) | 4 | 2 | 1 | 1 | , |
| Logotyp på skärmloop / programblad | stor | medel | liten | liten | namn |
| Omnämnande från scen | ja | ja | , | , | , |
| Egen yta/monter | 6x6 m | 4x4 m | 3x3 m | , | , |
| Biljetter | 20 | 12 | 6 | 4 | 2 |
| VIP-pass (område/mat) | 6 | 4 | 2 | , | , |
| Parkering (reserverad) | 4 | 2 | 1 | , | , |
| Branschexklusivitet | ja | ja | , | , | , |
| Efterrapport (besökarsiffror, bilder) | ja | ja | ja | ja | ja |

Tillägg (à la carte): extra banner, scenomnämning, programannons, skärmloop-slot, sponsrat pris (t.ex. "Årets lastbil by X"), reserverad yta, middag/mingel. Obs: uppgifter om 36 guldsponsorer mot 1 huvud och 1 platina i importen tyder på att toppnivåerna kan vara underutnyttjade; paketanalys på importerad historik bör göras innan prislistan låses.

### 7.3 Digitala och fysiska ytor: vad som styr vad

- Webben: logotyp visas på `SponsorsPage` från nivå (`public_tier`) + godkänd logotyp. Storlek/ordning följer `packages.rank` och `deals.display_order`.
- Fysiskt: produktionsunderlag (banner-PDF/vektor, mått, tryckdeadline) är en leverabeltyp med spec; en `physical_production`-förmån skapar en uppgift för produktionsansvarig med tryckdeadline.
- Biljetter/VIP: Pretix är källan till biljetter (AGENTS.md). Förmånen `ticket_allocation` skapar i fas 2 vouchers via Edge Function (`truckmeet-pretix-vouchers`, Pretix-token bara server-side) och sparar kodlista och inlösta antal på dealen; i MVP är det en manuell uppgift med antal och mottagarlista som leverabel.

## 8. Offert, avtal och godkännande

### 8.1 Flöde

1. Säljaren väljer paket och tillägg på dealen → utkast till **offert** (version 1). Priser räknas ut (rader, moms, summa) och sparas som `snapshot jsonb`.
2. Rabatt över 10 % eller belopp över gräns, eller avvikelse från paketets förmåner → status `pending_approval`, `sponsor_manager` godkänner (`approval_requests`, fas 2; i MVP ett fält `approved_by` som krävs för skickning över gränsen).
3. Offerten skickas (MVP: utskriftsvy/PDF + e-postmall som kopieras; fas 2: unik offertlänk). Status `sent`, uppgift "följ upp" skapas automatiskt (+5 arbetsdagar).
4. **Godkännande**: MVP = manuellt "Markera som godkänd" med obligatoriskt bevis (uppladdad underskriven PDF eller vidarebefordrat e-postsvar) och vem som godkände. Fas 2 = sponsorn klickar "Godkänn offert" på offertsidan; vi sparar namn, e-post, tidpunkt, IP, offertversionens hash och villkorsversion. För B2B i Sverige är bekräftat klick-godkännande ett giltigt avtal (ingen formkrav), men BankID-signering (fas 3, t.ex. via e-signeringstjänst) bör erbjudas för kommun och stora belopp.
5. Vid godkännande: dealen → `won`, tidigare offertversioner → `superseded`, `agreements`-rad skapas med status `signed`, onboardingautomation startar (avsnitt 10).
6. Ändringar efter godkännande görs som ny offertversion (tillägg/ändring) som kräver nytt godkännande; originalet bevaras.

### 8.2 Avtalsvillkor (`terms_versions`)

Standardvillkor som versioneras och refereras av varje offert: omfattning, motprestationer och leveransfrister för underlag, betalningsvillkor (förslag 30 dagar, delbetalning möjlig), avbokning och inställt event/force majeure (återbetalning eller överföring till nästa år), användning av sponsorns varumärke, exklusivitet, ansvar, personuppgiftsbehandling. Texten ska granskas av jurist eller föreningens revisor innan första utskick; modellen låser ingen formulering.

### 8.3 Mallar (`message_templates`)

Fält: `key`, kanal (`email`, `sms`, `call_script`, `letter`, `offer_cover`), ämne, brödtext (markdown med `{{variabel}}`), tillåtna variabler (vitlista: `kontakt.fornamn`, `organisation.namn`, `event.namn`, `event.datum`, `paket.namn`, `agare.namn`, `agare.telefon`, `offert.summa`, `offert.giltig_till`, `leveranslista`), version, aktiv, stadiehint. Renderas i klienten (ingen kodkörning i mallar). Aktivitet loggas när mallen används.

Mallset som ska finnas från start:
1. Första kontakt, e-post (ny lead)
2. Samtalsmanus (kort, med invändningshantering: "inte budget", "skicka info")
3. Uppföljning 1 (efter 5-7 dagar) och uppföljning 2 (efter 14 dagar)
4. Mötesanteckning/sammanfattning efter möte
5. Offert-följebrev
6. Offertpåminnelse
7. Förnyelse till befintlig sponsor (med förra årets resultat)
8. Välkommen + leveranslista (vid vinst)
9. Leveranspåminnelse (logotyp, text, banner, kontaktperson)
10. Faktura-följebrev / påminnelse
11. Tack efter event + rapport
12. Tack ändå (förlorad deal, håll dörren öppen)

Exempel, mall 1 (förslag):

> Ämne: Sponsra Åseda Truckmeet {{event.ar}}? Förslag för {{organisation.namn}}
>
> Hej {{kontakt.fornamn}}!
>
> Jag heter {{agare.namn}} och är med i Truckmeet i syd ideell förening, som arrangerar Åseda Truckmeet. Vi samlar varje år lastbilsintresserade från hela Småland och landet till Åseda, och vi har ett 60-tal lokala och regionala företag som partner.
>
> Jag tror att {{organisation.namn}} skulle passa bra som partner: era kunder och medarbetare finns i den publik vi når. Jag skickar gärna en kort översikt av våra paket, och tar gärna 15 minuter i telefon om det passar.
>
> Passar torsdag eller fredag?
>
> Vänliga hälsningar, {{agare.namn}}, {{agare.telefon}}
>
> Vill du inte få fler mejl från oss? Svara "stopp" så tar vi bort dig.

Exempel, mall 5 (offert-följebrev): kort, nämner paketnamn, summa exkl. moms, giltighetstid, vad som händer vid godkännande, hur man bekräftar.

## 9. Fakturering och betalstatus, gränssnitt mot bokföring

### 9.1 Vad Appen äger och inte äger

Appen äger **faktureringsunderlag** och **betalstatus som visning**. Bokföringssystemet (Fortnox, Visma, Bokio eller motsvarande; val öppet) äger verifikationer, kundreskontra, moms, bokföring. Appen bokför aldrig.

### 9.2 Modell

- `invoices`: per deal, en eller flera (delbetalningsplan, t.ex. 50 % vid avtal, 50 % E-60 dagar). Status (enum): `draft`, `ready_for_export`, `exported`, `sent`, `partially_paid`, `paid`, `overdue`, `credited`, `written_off`.
- `invoice_lines`: beskrivning, antal, à-pris (öre), momssats, bokföringskonto-hint, dimension/kostnadsställe (eventår, t.ex. "TM2027"), motpart/referens.
- `payments`: belopp, datum, källa (`manual`, `accounting_sync`, `bank_import`).
- Fält för extern koppling: `external_system`, `external_customer_id`, `external_invoice_id`, `external_invoice_no`, `external_url`, `ocr_or_reference`, `exported_at`, `last_synced_at`, `sync_error`.
- Fakturaadress, referens ("Er referens"), org.nr, e-faktura (Peppol-id) finns på organisationen; kommuner och myndigheter kräver ofta e-faktura och referenskod.
- Förfallodatum beräknas från villkoret; `overdue` sätts av nattjobb.
- `in_kind`-deals fakturas inte; de har i stället ett "motvärdesunderlag" (värde per sida) som ekonomi bokför enligt revisorns anvisning.

### 9.3 Adaptergränssnitt (utan att bygga bokföringen)

Kontraktet är ett JSON-underlag + en adapter per system:

```ts
interface InvoiceBasis {            // skickas ut
  basisId: string; dealId: string; eventYear: number;
  customer: { orgId: string; name: string; orgNo?: string; address: Address;
              email?: string; peppolId?: string; reference?: string };
  lines: { text: string; qty: number; unitPriceOre: number; vatRate: number;
           accountHint?: string; costCenter?: string }[];
  dueDate: string; paymentTerms: string; notes?: string;
}
interface AccountingAdapter {
  upsertCustomer(c: InvoiceBasis['customer']): Promise<{ externalId: string }>;
  createInvoice(b: InvoiceBasis): Promise<{ externalId: string; number: string; url?: string }>;
  fetchStatuses(externalIds: string[]): Promise<{ externalId: string; status: 'sent'|'paid'|'partial'|'overdue'|'credited'; paidOre: number; paidOn?: string }[]>;
}
```

Införande i tre steg:
- **A (MVP)**: knapp "Skapa underlag" → CSV/Excel (en rad per fakturarad, svenska rubriker) att läsa in eller skriva in i bokföringssystemet; ekonomi fyller i fakturanummer och trycker "Markera fakturerad". Betalning markeras manuellt eller via uppladdad CSV/kundreskontra-export (matchning på fakturanummer/OCR).
- **B (fas 2)**: periodisk import av betalstatus (CSV från bokföringssystemet eller bankens kontoutdrag, SIE kan vara hjälpmedel).
- **C (fas 2/3)**: API-adapter i Edge Function `truckmeet-accounting-sync`, med `accounting_sync_log` (förfrågan, svar, fel, idempotensnyckel = `basisId`). Skapa faktura i **utkast** och låt ekonomi godkänna i bokföringssystemet, så att ingen faktura skickas utan mänsklig kontroll. API-nycklar i Edge Function-secrets, aldrig i klienten.

Notera: momsbehandling av sponsring (motprestation = skattepliktig tjänst, hur föreningens momsregistrering ser ut, hur varor/tjänster bokförs) ska avgöras av föreningens ekonom/revisor. Modellen bär momssats och konto-hint per rad så att beslutet kan ändras utan kodändring.

## 10. Leverabler per sponsor och onboardingautomation

### 10.1 Modell

- `deliverable_types`: nyckel, namn, spec (jsonb: tillåtna filtyper, minsta bredd/höjd, maxstorlek, bakgrund, färgläge, textlängd, mallar/exempel att ladda ner), standardfrist (dagar före event).
- `deal_deliverables`: dealen, typ, källförmån, status (enum `missing`, `requested`, `received`, `in_review`, `approved`, `rejected`, `published`), frist, `asset_path` eller `text_value`, avslagsorsak, `requested_at`, `last_reminded_at`, `received_at`, `approved_by`.

Standardtyper:
| Typ | Spec (förslag, bekräfta med tryckeri/webb) | Krävs för |
|---|---|---|
| `logo_vector` | SVG/PDF/EPS | tryck, skärm |
| `logo_web` | PNG/WebP med transparens, min 800 px bred, max 5 MB | hemsidan |
| `blurb` | text, 300-600 tecken, svenska | partnersidan |
| `website_url` | giltig URL | länk |
| `banner_artwork` | PDF/AI, mått enligt yta, 300 dpi, beskärning | banner |
| `contact_person` | namn, e-post, telefon (för drift under eventet) | alla |
| `ticket_recipients` | lista namn/e-post | biljetter/VIP |
| `social_handle` | länk | omnämnanden |
| `booth_requirements` | el, mått, rigg | monter |

Checklistan per sponsor visas som en rad med färgstatus och "X av Y klara"; på dashboarden ett värde över alla sponsorer.

### 10.2 Hantering av filer och publicering

- Originalfiler lagras i **privat** bucket `sponsor-assets` (sökväg `event/<år>/deal/<deal-id>/...`). Dagens publika bucket `truckmeet-media` där alla inloggade kan skriva/radera ska inte användas för detta.
- Godkänd logotyp bearbetas av Edge Function (`truckmeet-sponsor-assets`, fas 2; MVP: manuell uppladdning av webp) till webp-varianter som läggs i **publik** bucket `sponsor-public`. SVG sanitiseras (eller avvisas för publik visning) eftersom SVG kan innehålla skript.
- `public_sponsors` inkluderar en deal först när: stadium `won`, `publish_on_site = true`, `logo_web` är `approved`, och eventet är aktivt. Hemsidan visas därmed automatiskt utan manuell tabellredigering.

### 10.3 Onboarding vid vinst (automation)

När dealen blir `won`:
1. `deal_deliverables` skapas från paketets förmåner och leverabeltyper, med frister relativt eventdatum.
2. `agreements`-rad och fakturor enligt betalningsplan skapas i status `draft`.
3. Uppgifter: välkomstmejl + leveranslista (säljaren, +1 dag), faktura klar att exportera (ekonomi), "be om två tips på nya sponsorer" (säljaren, +14 dagar).
4. `fulfilment_status` → `onboarding`.
5. Notis till `content_editor` och ekonomi.
Frister för underlag: påminnelse 14, 7 och 2 dagar före frist; efter frist eskaleras till säljaren och sponsoransvarig.

## 11. Dashboards

Alla siffror kommer från databasvyer (RLS gäller; `board_viewer` får en aggregatvy utan personuppgifter).

**Sponsorjakt-översikt (per event)**:
- Summa vunnet mot mål: stapel "vunnet / mål", med mål per event och per paketnivå (`sponsor_goals(event_id, total_ore, tier, target_count, owner_id)`), plus gap.
- Viktad pipeline och **prognos**: `prognos = vunnet + Σ(belopp × sannolikhet)` för öppna deals, med sannolikhet från `stage_config` (förnyelse/nyförsäljning) och justerad av kvalificeringspoäng. Visas som intervall: lägsta (bara vunnet + offert-skickade ≥ 70 %) / väntat / högsta.
- Pipeline per stadium: antal och belopp (tratt).
- Konvertering: lead → kontaktad → dialog → offert → vunnen i %, per källa, per säljare, per paketnivå. Genomsnittlig ledtid per stadium (från `deal_stage_history`).
- Förnyelsegrad: andel av förra årets sponsorer som förnyat, per nivå.
- Förluster per orsak.
- **Uppföljning som släpar**: antal och lista (försenade uppgifter, deals utan aktivitet över gräns, offerter utan svar, osignerade avtal).
- Leveranser: % leverabler klara, antal försenade, nästa tryckdeadline.
- Pengar: fakturerat, betalt, förfallet, förväntat kassaflöde per månad.
- Personlig vy: "mina deals, mitt mål, mina försenade".

Exempel på prognosvy (skiss):

```sql
create view truckmeet.v_sponsor_forecast as
select d.event_id,
  coalesce(sum(d.amount_ore) filter (where d.stage = 'won'), 0)                 as won_ore,
  coalesce(sum((d.amount_ore * sc.probability)::bigint)
           filter (where d.stage in ('lead','contacted','dialogue','offer_sent','negotiation')), 0) as weighted_open_ore,
  coalesce(sum(d.amount_ore) filter (where d.stage in ('offer_sent','negotiation')), 0)          as in_offer_ore,
  count(*) filter (where d.stage not in ('won','lost','on_hold')
                   and (d.last_activity_at < now() - make_interval(days => sc.stale_after_days)
                        or d.next_step_due < current_date))                      as lagging_count
from truckmeet.deals d
join truckmeet.stage_config sc on sc.stage = d.stage and sc.is_renewal = d.is_renewal
group by d.event_id;
```

## 12. Datamodell (SQL-skiss för Postgres/Supabase)

Skiss, inte färdig migration. Skrivs som nya tidsstämplade filer i `supabase/migrations/` (append-only). Inga `anon`-policyer på CRM-tabeller. Ägarskap för migrationskedjan avgörs av konsolideringsspåret (SP-00).

```sql
create schema if not exists truckmeet;
create extension if not exists citext with schema extensions;
create extension if not exists pg_trgm with schema extensions;
set search_path = truckmeet, public;

-- ===== ENUMS =====
create type staff_role as enum ('super_admin','sponsor_manager','sponsor_sales','finance',
                                'content_editor','board_viewer','volunteer');
create type org_kind as enum ('company','municipality','public_body','association','person');
create type deal_kind as enum ('cash','in_kind','mixed','grant');
create type deal_stage as enum ('lead','contacted','dialogue','offer_sent','negotiation','won','lost','on_hold');
create type lost_reason as enum ('price','no_budget','timing','chose_other_event','no_response','not_a_fit','internal_policy','other');
create type fulfilment_status as enum ('not_started','onboarding','awaiting_assets','ready','live','delivered','reported');
create type lead_source_kind as enum ('renewal','referral','volunteer_tip','inbound_form','event_onsite',
                                      'exhibitor_employer','outbound_research','partner_network','import');
create type activity_type as enum ('call','email_out','email_in','meeting','sms','note','stage_change','system');
create type activity_outcome as enum ('reached','no_answer','left_message','positive','negative','neutral');
create type task_kind as enum ('followup','send_offer','send_agreement','chase_assets','invoice','renewal','production','other');
create type benefit_category as enum ('digital','physical','hospitality','exposure_event','exclusivity','other');
create type delivery_kind as enum ('asset_upload','physical_production','ticket_allocation','manual_task','none');
create type public_tier as enum ('main','platinum','gold','silver','bronze');
create type offer_status as enum ('draft','pending_approval','sent','viewed','accepted','declined','expired','superseded');
create type agreement_status as enum ('draft','sent','signed','void');
create type invoice_status as enum ('draft','ready_for_export','exported','sent','partially_paid','paid','overdue','credited','written_off');
create type deliverable_status as enum ('missing','requested','received','in_review','approved','rejected','published');
create type legal_basis as enum ('legitimate_interest','consent','contract');
create type contact_role as enum ('decision_maker','economy','marketing','operations','other');

-- ===== PERSONAL / BEHÖRIGHET =====
create table staff_members (
  user_id      uuid primary key references auth.users(id) on delete cascade,
  display_name text not null,
  email        citext not null,
  phone        text,
  roles        staff_role[] not null default '{}',
  is_active    boolean not null default true,
  created_at   timestamptz not null default now()
);

create function has_role(variadic wanted staff_role[]) returns boolean
language sql stable security definer set search_path = truckmeet, public as $$
  select exists (select 1 from staff_members s
                 where s.user_id = auth.uid() and s.is_active and s.roles && wanted);
$$;

-- ===== LEADKÄLLOR OCH ORGANISATIONER =====
create table lead_sources (
  id uuid primary key default gen_random_uuid(),
  kind lead_source_kind not null,
  label text not null,                       -- t.ex. "Tips från Åkeri X", "Import 2025"
  created_at timestamptz not null default now()
);

create table sponsor_orgs (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  name_normalized text generated always as (lower(regexp_replace(name,'[^a-zA-Z0-9åäöÅÄÖ]','','g'))) stored,
  kind org_kind not null default 'company',
  org_no text check (org_no is null or org_no ~ '^\d{6}-?\d{4}$'),
  website_url text, domain text,
  industry text, municipality text, city text, employees_band text,
  billing_name text, billing_address jsonb, billing_email citext, peppol_id text, billing_reference text,
  relationship_owner_id uuid references staff_members(user_id),
  tags text[] not null default '{}',
  notes text,                               -- varning i UI: inga känsliga personuppgifter
  import_batch_id uuid,
  created_by uuid references staff_members(user_id),
  created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
  archived_at timestamptz
);
create unique index sponsor_orgs_orgno_uq on sponsor_orgs(org_no) where org_no is not null;
create index sponsor_orgs_name_trgm on sponsor_orgs using gin (name_normalized extensions.gin_trgm_ops);
create index sponsor_orgs_domain_ix on sponsor_orgs(domain);

create table sponsor_contacts (            -- personuppgifter: strikt RLS
  id uuid primary key default gen_random_uuid(),
  org_id uuid not null references sponsor_orgs(id) on delete cascade,
  first_name text not null, last_name text, title text,
  role contact_role not null default 'other',
  email citext, phone text, is_primary boolean not null default false,
  source_id uuid references lead_sources(id),
  legal_basis legal_basis not null default 'legitimate_interest',
  collected_at timestamptz not null default now(),
  last_verified_at timestamptz,
  info_notice_sent_at timestamptz,         -- art. 14-information skickad
  do_not_contact boolean not null default false,
  anonymized_at timestamptz,
  import_batch_id uuid,
  created_by uuid references staff_members(user_id),
  created_at timestamptz not null default now(), updated_at timestamptz not null default now()
);
create index on sponsor_contacts(org_id);
create index on sponsor_contacts(email);

create table suppressions (                -- spärrlista; kontrolleras vid utskick och import
  id uuid primary key default gen_random_uuid(),
  email_hash bytea not null unique,        -- sha256(lower(email))
  reason text not null, created_at timestamptz not null default now(),
  created_by uuid references staff_members(user_id)
);

create table lead_tips (                    -- "Tipsa en lead" från volontärer
  id uuid primary key default gen_random_uuid(),
  tipped_by uuid not null default auth.uid() references staff_members(user_id),
  company_name text not null, contact_hint text, note text,
  status text not null default 'new' check (status in ('new','converted','dismissed')),
  converted_deal_id uuid, created_at timestamptz not null default now()
);

-- ===== PAKET, FÖRMÅNER, YTOR =====
create table packages (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references events(id) on delete cascade,
  name text not null, public_tier public_tier,       -- null = ej publik nivå
  rank int not null, price_ore bigint not null check (price_ore >= 0),
  max_count int, description text,
  vat_rate numeric(4,3) not null default 0.25,
  accounting_hint jsonb,                              -- konto/dimension, fylls av ekonomi
  is_active boolean not null default true,
  unique (event_id, name)
);
create table benefit_catalog (
  id uuid primary key default gen_random_uuid(),
  key text unique not null, name text not null, description text,
  category benefit_category not null, delivery delivery_kind not null default 'none',
  deliverable_type_keys text[] not null default '{}', unit text
);
create table package_benefits (
  package_id uuid references packages(id) on delete cascade,
  benefit_id uuid references benefit_catalog(id),
  quantity numeric not null default 1, notes text,
  primary key (package_id, benefit_id)
);
create table placements (                              -- ytinventarie per event
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references events(id) on delete cascade,
  name text not null, kind text not null,              -- 'banner','screen','program','booth','naming'
  capacity int not null default 1, is_exclusive boolean not null default false,
  spec jsonb, map_poi_id uuid, unique (event_id, name)
);

-- ===== DEAL =====
create table deals (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references events(id),
  org_id uuid not null references sponsor_orgs(id),
  owner_id uuid references staff_members(user_id),
  kind deal_kind not null default 'cash',
  stage deal_stage not null default 'lead',
  is_renewal boolean not null default false,
  renewal_of_deal_id uuid references deals(id),
  package_id uuid references packages(id),
  amount_ore bigint not null default 0 check (amount_ore >= 0),   -- exkl. moms, uppdateras från godkänd offert
  in_kind_value_ore bigint not null default 0,
  amount_confirmed boolean not null default false,                 -- false för importerade utan belopp
  qualification jsonb not null default '{}',                       -- 5 ja/nej
  source_id uuid references lead_sources(id),
  next_step text, next_step_due date,
  last_activity_at timestamptz,
  stage_changed_at timestamptz not null default now(),
  lost_reason lost_reason, lost_note text, resume_on date,
  fulfilment fulfilment_status not null default 'not_started',
  publish_on_site boolean not null default false, display_order int not null default 100,
  import_batch_id uuid,
  created_by uuid references staff_members(user_id),
  created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
  constraint open_deal_needs_next_step check
    (stage in ('won','lost','on_hold') or (next_step is not null and next_step_due is not null)),
  constraint lost_needs_reason check (stage <> 'lost' or lost_reason is not null),
  constraint hold_needs_date check (stage <> 'on_hold' or resume_on is not null),
  constraint open_deal_needs_owner check (stage in ('lost','on_hold','lead') or owner_id is not null)
);
create unique index deals_one_open_per_org_event on deals(event_id, org_id)
  where stage not in ('lost');
create index on deals(owner_id, stage); create index on deals(event_id, stage);

create table stage_config (
  stage deal_stage, is_renewal boolean,
  probability numeric(3,2) not null check (probability between 0 and 1),
  stale_after_days int not null default 14,
  primary key (stage, is_renewal)
);
create table deal_stage_history (
  id bigint generated always as identity primary key,
  deal_id uuid not null references deals(id) on delete cascade,
  from_stage deal_stage, to_stage deal_stage not null,
  changed_by uuid, changed_at timestamptz not null default now()
);
create table deal_items (
  id uuid primary key default gen_random_uuid(),
  deal_id uuid not null references deals(id) on delete cascade,
  benefit_id uuid references benefit_catalog(id), description text not null,
  quantity numeric not null default 1, unit_price_ore bigint not null default 0,
  vat_rate numeric(4,3) not null default 0.25,
  placement_id uuid references placements(id), reason text
);
create table sponsor_goals (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references events(id), tier public_tier, owner_id uuid references staff_members(user_id),
  target_ore bigint, target_count int
);

-- ===== LOGG OCH UPPGIFTER =====
create table sponsor_activities (
  id uuid primary key default gen_random_uuid(),
  deal_id uuid references deals(id) on delete cascade,
  org_id uuid not null references sponsor_orgs(id) on delete cascade,
  contact_id uuid references sponsor_contacts(id) on delete set null,
  type activity_type not null, outcome activity_outcome,
  direction text check (direction in ('in','out')),
  summary text not null, occurred_at timestamptz not null default now(),
  external_message_id text, created_by uuid references staff_members(user_id)
);
create index on sponsor_activities(deal_id, occurred_at desc);

create table sponsor_tasks (
  id uuid primary key default gen_random_uuid(),
  deal_id uuid references deals(id) on delete cascade,
  kind task_kind not null default 'followup', title text not null,
  due_on date not null, assignee_id uuid references staff_members(user_id),
  snoozed_until date, done_at timestamptz, done_by uuid,
  auto_generated boolean not null default false, rule_key text,
  unique (deal_id, rule_key) deferrable                      -- idempotens för automationer
);
create index on sponsor_tasks(assignee_id, due_on) where done_at is null;

-- ===== OFFERT, AVTAL =====
create table terms_versions (
  id uuid primary key default gen_random_uuid(), version int not null unique,
  body_md text not null, published_at timestamptz not null default now()
);
create table offers (
  id uuid primary key default gen_random_uuid(),
  deal_id uuid not null references deals(id) on delete cascade,
  version int not null, status offer_status not null default 'draft',
  snapshot jsonb not null,                                  -- paket, rader, belopp, förmåner
  total_ex_vat_ore bigint not null, vat_ore bigint not null,
  valid_until date, terms_version_id uuid references terms_versions(id),
  approved_by uuid references staff_members(user_id), approved_at timestamptz,
  token_hash bytea unique, token_expires_at timestamptz,    -- fas 2: offertlänk
  sent_at timestamptz, viewed_at timestamptz,
  accepted_at timestamptz, accepted_by_name text, accepted_by_email citext,
  accepted_ip inet, accepted_method text check (accepted_method in ('manual_evidence','click_accept','esign')),
  evidence_path text, pdf_path text,
  created_by uuid references staff_members(user_id), created_at timestamptz not null default now(),
  unique (deal_id, version)
);
create table agreements (
  id uuid primary key default gen_random_uuid(),
  deal_id uuid not null references deals(id) on delete cascade,
  offer_id uuid references offers(id), status agreement_status not null default 'draft',
  signed_at timestamptz, signed_file_path text, notes text
);

-- ===== FAKTUROR =====
create table invoices (
  id uuid primary key default gen_random_uuid(),
  deal_id uuid not null references deals(id), seq int not null default 1,
  status invoice_status not null default 'draft',
  amount_ex_vat_ore bigint not null, vat_ore bigint not null,
  due_on date, trigger_text text,                           -- t.ex. "vid avtal" / "E-60 dagar"
  external_system text, external_customer_id text, external_invoice_id text,
  external_invoice_no text, external_url text, payment_reference text,
  exported_at timestamptz, sent_at timestamptz, paid_at timestamptz, paid_ore bigint not null default 0,
  last_synced_at timestamptz, sync_error text,
  unique (deal_id, seq)
);
create table invoice_lines (
  id uuid primary key default gen_random_uuid(), invoice_id uuid not null references invoices(id) on delete cascade,
  text text not null, quantity numeric not null default 1, unit_price_ore bigint not null,
  vat_rate numeric(4,3) not null, account_hint text, cost_center text
);
create table payments (
  id uuid primary key default gen_random_uuid(), invoice_id uuid not null references invoices(id),
  amount_ore bigint not null, paid_on date not null,
  source text not null check (source in ('manual','accounting_sync','bank_import')), note text
);
create table accounting_sync_log (
  id bigint generated always as identity primary key, invoice_id uuid references invoices(id),
  direction text not null check (direction in ('out','in')), idempotency_key text,
  request jsonb, response jsonb, ok boolean not null, created_at timestamptz not null default now()
);

-- ===== LEVERABLER =====
create table deliverable_types (
  key text primary key, name text not null, spec jsonb not null default '{}',
  default_due_days_before_event int not null default 45
);
create table deal_deliverables (
  id uuid primary key default gen_random_uuid(),
  deal_id uuid not null references deals(id) on delete cascade,
  type_key text not null references deliverable_types(key),
  source_benefit_id uuid references benefit_catalog(id),
  status deliverable_status not null default 'missing', due_on date,
  asset_path text, text_value text, reject_reason text,
  requested_at timestamptz, last_reminded_at timestamptz, received_at timestamptz,
  approved_by uuid references staff_members(user_id), approved_at timestamptz,
  unique (deal_id, type_key, source_benefit_id)
);

-- ===== MALLAR, IMPORT, REVISION =====
create table message_templates (
  id uuid primary key default gen_random_uuid(), key text not null, version int not null default 1,
  channel text not null, subject text, body_md text not null, stage_hint deal_stage,
  is_active boolean not null default true, unique (key, version)
);
create table import_batches (
  id uuid primary key default gen_random_uuid(), source text not null, filename text,
  stats jsonb, created_by uuid, created_at timestamptz not null default now(), rolled_back_at timestamptz
);
create table sponsor_audit_log (
  id bigint generated always as identity primary key, at timestamptz not null default now(),
  actor uuid default auth.uid(), table_name text not null, row_id text, op text not null,
  old_row jsonb, new_row jsonb
);

-- ===== RLS (princip, utdrag) =====
alter table deals enable row level security;
create policy deals_read on deals for select to authenticated
  using (has_role('super_admin','sponsor_manager','sponsor_sales','finance','content_editor'));
create policy deals_insert on deals for insert to authenticated
  with check (has_role('super_admin','sponsor_manager') or (has_role('sponsor_sales') and (owner_id = auth.uid() or owner_id is null)));
create policy deals_update on deals for update to authenticated
  using (has_role('super_admin','sponsor_manager') or (has_role('sponsor_sales') and (owner_id = auth.uid() or owner_id is null)))
  with check (has_role('super_admin','sponsor_manager') or (has_role('sponsor_sales') and (owner_id = auth.uid() or owner_id is null)));
-- inga delete-policyer: deals arkiveras/förloras, raderas bara av super_admin via RPC
alter table sponsor_contacts enable row level security;
create policy contacts_read on sponsor_contacts for select to authenticated
  using (has_role('super_admin','sponsor_manager','sponsor_sales','finance') and anonymized_at is null);
alter table invoices enable row level security;
create policy invoices_all on invoices for all to authenticated
  using (has_role('super_admin','finance','sponsor_manager')) with check (has_role('super_admin','finance'));
alter table lead_tips enable row level security;
create policy tips_insert on lead_tips for insert to authenticated with check (tipped_by = auth.uid());
create policy tips_read on lead_tips for select to authenticated
  using (tipped_by = auth.uid() or has_role('super_admin','sponsor_manager'));
revoke all on all tables in schema truckmeet from anon;   -- och default privileges för framtida tabeller

-- ===== PUBLIK PROJEKTION (enda anon-yta) =====
create view public_sponsors as          -- security_invoker = false: körs med ägarens rätt, kolumnerna är hårt utvalda
select o.id, o.name, coalesce(dd_text.text_value,'') as description,
       'https://<storage>/sponsor-public/' || dd_logo.asset_path as logo_url,
       coalesce(o.website_url,'') as website_url, p.public_tier::text as tier,
       d.display_order
from deals d
join sponsor_orgs o on o.id = d.org_id
join packages p on p.id = d.package_id
join events e on e.id = d.event_id and e.is_active
join deal_deliverables dd_logo on dd_logo.deal_id = d.id and dd_logo.type_key = 'logo_web' and dd_logo.status in ('approved','published')
left join deal_deliverables dd_text on dd_text.deal_id = d.id and dd_text.type_key = 'blurb' and dd_text.status in ('approved','published')
where d.stage = 'won' and d.publish_on_site and p.public_tier is not null;
grant select on public_sponsors to anon, authenticated;
```

Triggers/funktioner (beskrivna, inte utskrivna): `touch_updated_at`, `log_stage_change` (history + systemaktivitet + `stage_changed_at`), `touch_last_activity`, `sync_deal_amount_from_offer`, `enforce_placement_capacity`, `audit_row`, `anonymize_contact(id)` (nollar namn/e-post/telefon, sätter `anonymized_at`, lägger e-post-hash i `suppressions` vid begäran), `transfer_deals(from, to)`, `create_onboarding(deal_id)`.

Hemsidan: `useSponsors` byter `from('sponsors')` till `from('public_sponsors')` med samma kolumnnamn (`name, description, logo_url, website_url, tier, display_order`), så `groupSponsorsByTier` och `SponsorsPage` behöver inte ändras. JSON-fallbacken tas bort efter import. Befintlig `sponsors`-tabell och `AdminSponsorsPage` tas bort efter cutover.

## 13. Skärmar (wireframes i text)

Allt ligger i Appen under "Sponsorer". Mobil först för snabbhandlingar, skrivbord för pipeline och offert.

### 13.1 Dashboard

```
┌ Sponsorer 2027 ─────────────────────────── [Event ▾] [Mina | Alla] ┐
│ VUNNET / MÅL          PROGNOS (lägsta · väntat · högsta)           │
│ ████████░░░░ 312 000 / 600 000 kr (52 %)   410 000 · 468 000 · 540 000 │
├ TRATT ────────────────────┬ SLÄPAR (7) ────────────────────────────┤
│ Lead         34   85 000  │ ! Offert utan svar 9 d: Åkeri Hult  [Anna]│
│ Kontaktad    21  120 000  │ ! Ingen aktivitet 16 d: Däck & Bil  [Erik]│
│ Dialog       12  180 000  │ ! Avtal ej signerat 8 d: Bygg AB    [Anna]│
│ Offert        8  150 000  │ ! 3 uppgifter försenade             [Erik]│
│ Förhandling   3   70 000  ├ LEVERANSER ───────────────────────────┤
│ Vunnet       22  312 000  │ 64 % klara · 5 försenade · tryck 12/5  │
├ KONVERTERING / KÄLLA ─────┼ PENGAR ──────────────────────────────┤
│ Förnyelse 71 %  Tips 22 % │ Fakturerat 240 000 · Betalt 180 000     │
│ Inkommande 15 %  Övrigt 9 │ Förfallet 20 000 · Kommande 60 000      │
└───────────────────────────┴────────────────────────────────────────┘
```

### 13.2 Pipeline (kanban/lista)

```
[Kanban|Lista] [Ägare ▾][Paket ▾][Källa ▾][Sök…]        [+ Ny lead] [Importera]
 LEAD (34)      KONTAKTAD (21)   DIALOG (12)    OFFERT (8)    FÖRHANDLING (3)   VUNNEN (22)
┌───────────┐  ┌────────────┐  ┌───────────┐ …
│Åkeri Hult │  │Däck & Bil  │  │Bygg AB    │
│Guld · 40k │  │Silver · 20k│  │Platina 80k│
│Anna  ●●●○○│  │Erik   16 d!│  │Anna  idag │
│→ ring tis │  │→ ring ons  │  │→ möte 12/3│
└───────────┘  └────────────┘  └───────────┘
```
Drag mellan kolumner öppnar vid behov dialog för utgångskrav (t.ex. förlustorsak).

### 13.3 Dealvy

```
┌ Åkeri Hult AB · 2027 · Guld (40 000 kr)  [Offert skickad] ─ Ansvarig: Anna ▾ ┐
│ SÄLJ ◉ OFFERT SKICKAD  AVTAL ○ ej signerat  LEVERANS ○ 0/6  BETALNING ○ –     │
│ Nästa steg: Ring och fråga om offerten · tor 14/3        [Klar + logga + nästa] │
├ Översikt | Aktivitet | Offert & paket | Avtal | Fakturor | Leverabler | Filer ┤
│ Kontakter: Lars Hult (beslut) 070… · Eva (ekonomi) …    Kvalificering ●●●○○   │
│ Aktivitet: [+ Samtal][+ Mejl][+ Möte][+ Anteckning]  Mall ▾                    │
│  12/3 Samtal, Lars: positiv, vill se banner-placering                         │
│  5/3  Mejl ut: offert v2 skickad                                              │
└────────────────────────────────────────────────────────────────────────────┘
```

### 13.4 Min dag

```
Idag tis 12 mars                                  [Snooze] [Klar]
FÖRSENADE (2)  ☐ Ring Däck & Bil (förf. 8/3)      → Däck & Bil
IDAG (3)       ☐ Skicka offert v1                  → Bygg AB
               ☐ Följ upp offert                   → Åkeri Hult
DENNA VECKA (6) …
Tips att hantera (2): "Verkstaden i Lenhovda" [Skapa deal][Avfärda]
```

### 13.5 Offertbyggare

```
Paket: [Guld ▾]  Tillägg: [+ Extra banner 5 000] [+ Scenomnämning 3 000]
Rad                               Antal   À-pris    Summa
Guld-paket                           1   40 000   40 000
Extra banner (staket 4)              1    5 000    5 000
Rabatt: förnyelse 5 %                       -2 250   (kräver godkännande >10 %)
Summa exkl. moms 42 750 · moms 10 688 · totalt 53 438      Giltig till [2027-03-31]
Villkor v3 ▾    Yta: Staket 4 [reserverad ✓]
[Spara utkast] [Förhandsgranska/PDF] [Skicka] ........ [Markera godkänd + bevis]
```

### 13.6 Leverabler (intern och i fas 2 sponsorportal)

```
Åkeri Hult AB — leveranslista                            Klar 3 av 6
✓ Logotyp (webb)        godkänd 3/3
✓ Webbadress            klar
✓ Kontaktperson         klar
◐ Logotyp (vektor)      mottagen · granska  [Godkänn][Avslå + orsak]
○ Bannerunderlag        saknas · frist 1/5 · påmind 2×   [Påminn nu]
○ Biljettmottagare (6)  saknas · frist 1/6
```
Sponsorportalen (fas 2) visar samma lista via en personlig länk, med uppladdning, mall att ladda ner och direkt validering av filformat och upplösning.

### 13.7 Övriga skärmar

- **Organisationer och kontakter**: sök, filter, dubblettvarning, historik över år ("2024 Silver 20 000, 2025 Guld 35 000").
- **Paket och ytor** (sponsor_manager): paketmatris, förmånskatalog, ytinventarie med beläggning ("Staket 1-6: 5 av 6 bokade"), tillägg, målsättningar.
- **Mallar**: lista, redigera, förhandsgranska med exempeldata.
- **Faktureringsunderlag** (finance): lista över klara/exporterade/förfallna, "Exportera CSV", "Importera betalningar", "Markera betald".
- **Import**: ladda fil → mappa kolumner → torrkörning med rapport (ny/dubblett/fel) → bekräfta → batch med återställning.
- **Inställningar och GDPR**: spärrlista, gallringsregler, kontaktbegäran (utdrag/radering), roller.
- **Mobil snabb-lägg-till**: ett fält för företagsnamn + valfri anteckning, "Tipsa en lead" för alla volontärer, "Logga samtal" med röstdiktering från tangentbordet.

## 14. Användarflöden

1. **Tipsa (volontär)**: Appen → Tipsa → företagsnamn, anteckning → Skicka. Sponsoransvarig får push, konverterar till organisation + deal och tilldelar.
2. **Ny lead (säljare)**: sök organisation → dubblettvarning → skapa organisation + kontakt (källa, rättslig grund automatiskt "berättigat intresse") → deal i `lead` → obligatoriskt nästa steg.
3. **Kontakt**: Min dag → ring → "Logga samtal" (utfall + sammanfattning) → "Nästa steg" (datum) → deal flyttas till `contacted`/`dialogue` med utgångskrav.
4. **Offert**: dealen i `dialogue` → välj paket + tillägg → utkast → (godkännande vid rabatt) → skicka → uppföljningsuppgift skapas automatiskt.
5. **Vinst**: godkännande registreras → onboardingautomationen: leveranslista, faktureringsunderlag, uppgifter, notiser.
6. **Ekonomi**: finance ser "klar för export" → exporterar underlag → bokför och fakturerar i bokföringssystemet → matar tillbaka fakturanummer → senare betalstatus.
7. **Leverans**: säljare/portalen samlar underlag → content_editor granskar → godkänd logotyp publiceras på hemsidan automatiskt → produktionsuppgifter (bannertryck) → eventuell biljett-/VIP-utdelning.
8. **Event**: "Leveransdag"-checklista per sponsor (banner uppe, VIP-armband, monter) som mobil lista.
9. **Efter event**: sponsorrapport (fas 3), tack-mall, förnyelsedeals skapas automatiskt för alla vunna deals, tilldelas säljaren som hade dem.
10. **Import/admin**: se avsnitt 16.

## 15. Automationer

Implementeras som databasfunktioner/triggers där det räcker (atomärt och testbart) och som schemalagda Edge Functions (`truckmeet-sponsor-automation`, pg_cron) där externa tjänster behövs. Alla skapade uppgifter har `rule_key` så att körningar är idempotenta.

| Utlösare | Åtgärd |
|---|---|
| Deal skapas utan ägare | Notis till sponsoransvarig |
| Aktivitet loggas | `last_activity_at` uppdateras; dialog för nästa steg |
| Stadiebyte | historik + systemaktivitet; vid `contacted` skapas uppföljning +5 dagar |
| Offert skickad | uppföljning +5 arbetsdagar; +10 dagar påminnelse till ansvarig |
| Offert utgår om 7 dagar | notis |
| Offert godkänd (`won`) | onboarding (avsnitt 10.3) |
| Avtal skickat, ej signerat 7 dagar | uppgift till ansvarig |
| Nattjobb | flagga "släpar" per `stale_after_days`; `overdue` på fakturor; `on_hold` med `resume_on` passerad → tillbaka till `lead` |
| 07:00 dagligen | sammanställning per person: försenade, idag, släpar, leverabler (push + e-post) |
| E-90/E-45/E-14 dagar | leveranspåminnelser till sponsor (fas 2) och ansvarig |
| Leverabel godkänd | publicering; om alla klara → `fulfilment = ready` |
| Faktura förfallen 5 dagar | uppgift till finance, notis till ansvarig |
| Event avslutat | förnyelsedeals skapas, tack-uppgifter |
| Kontakt utan aktivitet/verifiering 24 mån | föreslås för anonymisering (se GDPR) |
| Inkommande formulär/tips | rad i `lead_tips`/lead, notis |

## 16. Import av befintliga sponsorer och tidigare år

Enda importvägen går via `import_batches`; allt skapat får `import_batch_id` så hela importen kan rullas tillbaka.

1. **Befintliga 62** (`data/legacy-sponsors.json`): ett engångsskript (Node, körs lokalt med service-role mot staging först, aldrig i webbläsaren) som per post:
   - skapar `sponsor_orgs` (namn, webbplats; tom kontakt),
   - skapar en `deals`-rad för eventet 2026 med stadium `won`, `kind = cash`, `package` mappad från nivå (`Huvudpartner → main`, `Platinapartner → platinum`, `Guldpartner → gold`, `Silverpartner → silver`, `Bronspartner → bronze`), `amount_confirmed = false`, `publish_on_site = true`,
   - flyttar logotyp (`/imported-sponsors/*.webp`) till `sponsor-public` och skapar `deal_deliverables` `logo_web` = `approved`,
   - sparar beskrivningen som `blurb` (status `received` så att den granskas),
   - skapar källa "Import 2026 (gamla hemsidan)".
   Efter importen listar en kvalitetsrapport: saknar belopp (alla 62), saknar kontaktperson (alla), webbplats som inte matchar namn (t.ex. Uppvidinge Kommun → dekaltrim.nu), beskrivningar med text om annan sponsor (t.ex. JSC Koncernen), dubbletter. Dessa rättas av ansvarig innan förnyelsekampanjen.
2. **Tidigare år** (2025 och äldre, från kalkylblad/mejl): CSV-mall med kolumner `År, Företag, Org.nr, Kontaktperson, E-post, Telefon, Paket/nivå, Belopp exkl moms, Betalt (ja/nej), Anteckning, Källa`. Importgränssnitt (SP-07) gör kolumnmappning, torrkörning, regler för sammanslagning (org.nr, normaliserat namn, domän) och skapar historiska deals med stadium `won`/`lost` i respektive event.
3. **Förnyelse**: efter import skapas förnyelsedeals för 2027 (`is_renewal = true`, `renewal_of_deal_id` satt, stadium `lead`, ansvarig = den som ägde relationen eller ägarlös) med förra årets paket som förslag.
4. **Kontakter vid import** får `legal_basis = legitimate_interest`, källa och `collected_at`. Kontakter utan e-post, eller på spärrlistan, importeras inte. Personuppgiftsinformation (art. 14) skickas i första kontakten (mall 1 innehåller en länk till integritetstexten).

## 17. GDPR och B2B-kontaktdata

Denna del är tekniska åtgärder och rutiner, inte juridisk rådgivning; föreningens policy bör granskas av jurist.

- **Ansvarig**: Truckmeet i syd ideell förening är personuppgiftsansvarig. Biträden: Supabase, e-postleverantör, push, ev. bokföringssystem. Biträdesavtal behövs för varje; register över behandling (art. 30) skrivs i dokumentationen.
- **Rättslig grund**: berättigat intresse för B2B-kontakter (affärsroll, arbetsmailadress); samtycke krävs för e-postmarknadsföring till **fysiska personer**, vilket i praktiken inkluderar enskilda firmor. För dessa organisationer (`org_kind = person` eller flaggat) blockerar systemet massutskick och föreslår telefon/brev. Kontrolleras mot marknadsföringslagen, gärna med jurist.
- **Minimering**: endast namn, roll, arbetsmejl, arbetstelefon. Inga privata uppgifter, inga känsliga kategorier. Varning i anteckningsfält: skriv affärsinformation, inte personliga omständigheter.
- **Transparens**: art. 14-information vid första kontakten (länk i mallen) och `info_notice_sent_at`. Integritetstext på hemsidan.
- **Rättigheter**: registerutdrag per kontakt (RPC som samlar kontakt, aktiviteter, uppgifter), radering/anonymisering (`anonymize_contact`), invändning (`do_not_contact` + spärrlista med hash så att kontakten inte kommer tillbaka via import), rättelse.
- **Gallring**: kontakter utan aktivitet eller verifiering på 24 månader föreslås för anonymisering varje månad (manuellt godkännande i MVP). Fakturaunderlag sparas enligt bokföringslagens krav (normalt sju år, bekräfta med revisor); personnamn där kan inte raderas så länge bokföringsplikten gäller, men kopplas bort från CRM-kontakten.
- **Åtkomst**: se roller; audit-logg över ändringar; ingen export av kontaktregister för `board_viewer`/`volunteer`; massexport kräver `sponsor_manager` och loggas.
- **E-post**: SPF/DKIM/DMARC på avsändardomänen, avregistreringsmeddelande i varje utskick, spärrlista kontrolleras före sändning.
- **Publika flöden**: offertlänk och portal använder slumpad 256-bitars token, lagrad som hash, med utgångstid; inga personuppgifter i URL; Edge Functions har hastighetsbegränsning.

## 18. MVP, senare och uteslutet

**MVP (fas 1)**: allt som behövs för att köra jakten inför 2027 utan kalkylblad.
- Roller/RLS, audit-logg, spärrlista, gallringsförslag, GDPR-hjälpfunktioner.
- Organisationer, kontakter, dubblettkontroll, källor.
- Pipeline (kanban/lista), obligatoriskt nästa steg, aktivitetslogg, uppgifter, "Min dag", "Släpar".
- Paket, förmånskatalog, tillägg, ytinventarie med dubbelbokningsskydd.
- Offert (versioner, utskriftsvy/PDF, manuell godkännandeloggning med bevis), mallar som kopieras/öppnas i mejl (mailto) och loggas.
- Manuellt faktureringsunderlag (CSV) och manuell betalstatus.
- Leverabler: checklista, uppladdning av personal, granskning, publicering till `public_sponsors`.
- Dashboard (summa mot mål, tratt, prognos, släpar, leverans, pengar).
- Import av de 62 och CSV för tidigare år.
- Mobil snabb-lägg-till och tips; push för uppföljning.
- Hemsidans byte till `public_sponsors`; borttagning av gamla `AdminSponsorsPage` och `sponsors`-tabellen.

**Fas 2**: offertlänk med klickgodkännande; sponsorportal med uppladdning; e-postutskick och inkommande loggning (BCC-adress per deal); godkännandeflöde för rabatter; bokföringsadapter (betalstatus-import, därefter API); Pretix-vouchers för biljetter/VIP; sponsorformulär på hemsidan; automatiska logotypvarianter.

**Fas 3**: sponsorrapport/ROI (besökare från Pretix, räckvidd, bilder) som underlag för förnyelse; poängsättning och prospektlistor; BankID/e-signering; ytor på karta; AI-stöd för utkast till mejl och sammanfattning (endast som förslag, aldrig automatisk sändning).

**Uteslutet (avsiktligt)**: bokföring i Appen, egen betalningshantering/kortbetalning, skrapning av företagsregister, automatiska massutskick utan mänsklig granskning, fakturering direkt från Appen utan bokföringssystem.

## 19. Risker och motåtgärder

| # | Risk | Motåtgärd |
|---|---|---|
| R1 | Databasen är inte konsoliderad; två eventmodeller (Prisma-PascalCase och Bolt `events`) och olika auth-system. | SP-00/SP-01 först: verifiera aktuellt schema i databasen, välj `events` (uuid), en migrationskedja, Supabase Auth. Skriv inga CRM-migrationer mot ett oklart schema. |
| R2 | Kopierade RLS-mönster ("alla inloggade är admin", anon-policyer) läcker kontaktdata. | Inga anon-policyer på CRM; `has_role`; automatiska RLS-tester per roll; granskningskrav på varje migration. |
| R3 | Volontärer matar inte systemet. | Obligatoriskt nästa steg, snabb mobil inmatning, påminnelser som kommer från systemet, ett enda ställe att se "mina uppgifter". Mät användning första månaden. |
| R4 | Scope-kryp mot ett fullt CRM. | Fasning ovan; MVP-gräns; "uteslutet"-listan. |
| R5 | Dubbla kontakter mot samma företag. | Dubblettkontroll vid skapande, alla säljare ser alla organisationer. |
| R6 | Felaktig moms/bokföring av sponsring. | Underlag bär momssats och konto-hint; beslut av ekonom/revisor innan första faktura; adapter skapar bara utkast. |
| R7 | Juridiskt: avtalsvillkor, marknadsföringslagen, kommunens regler (bidrag vs sponsring). | Jurist granskar villkor och mallar; `deal_kind = grant`; blockera massutskick till enskilda firmor. |
| R8 | Publika filer: SVG med skript, publik bucket med skrivrätt för alla inloggade. | Privat original-bucket, sanerad publik variant, snäva storage-policyer. |
| R9 | Token för offert/portal läcker. | Hash i databas, utgångstid, engångsbruk för godkännande, hastighetsbegränsning, ingen personinformation i URL. |
| R10 | Nyckelperson försvinner. | `transfer_deals`, all historik i systemet, minst två `sponsor_manager`. |
| R11 | Importerad data har dåliga uppgifter (t.ex. fel webbadress, blandade beskrivningar). | Importkvalitetsrapport och manuell granskning före publicering; `amount_confirmed`-flagga. |
| R12 | Leverabler sent in, tryckdeadline missas. | Frister relativt eventdatum, eskalerande påminnelser, dashboardvärde, produktionsdeadlines som egna uppgifter. |
| R13 | Prognosen blir missvisande eftersom sannolikheterna är gissningar. | Visa intervall; kalibrera mot historiska stadiehistoriker efter första säsongen; låt sponsoransvarig justera. |
| R14 | Leverantörsbindning till bokföringssystem. | Adaptergränssnitt och CSV som reservväg. |

## 20. Öppna beslut för ägaren (innan bygget)

1. Målbelopp för 2027 per nivå och totalt, samt antal säljare och vem som är sponsoransvarig.
2. Prislista och paketinnehåll (matrisen i 7.2 är ett utkast).
3. Föreningens momsstatus och hur sponsring bokförs (ekonom/revisor).
4. Vilket bokföringssystem som används (styr adapter i fas 2).
5. Eventdatum 2027 och vilka sponsorer som är kontaktade/förnyade redan.
6. Avsändardomän och e-postleverantör för utskick; vem granskar villkor och mallar juridiskt.

## 21. Prioriterad arbetsordning (uppgifter för kodagent)

Principer: en branch per uppgift (AGENTS.md); migrationer append-only med nytt tidsstämplat filnamn; varje uppgift har tydlig "klart när"; RLS-test ingår i varje databasuppgift. Storlek: S (≤0,5 dag), M (1-2 dagar), L (3-5 dagar). Appen = repo `barorder` (modul `src/modules/sponsors/`), där inget annat anges. Efter SP-02 till SP-06 kan UI-uppgifterna köras parallellt av flera agenter.

### Fas 0: förutsättningar (blockerar allt)

- **SP-00 Beslut och schemaverifiering (M, människa + agent).** Läs verkligt schema i staging (`\dt truckmeet.*`), bekräfta `events`-tabellen, avgör var migrationerna bor (förslag: ett repo/mapp som äger databasen) och hur sponsorschemat namnges. Klart när: beslut dokumenterat och öppna frågor (avsnitt 20) besvarade eller flaggade.
- **SP-01 Auth och roller (L, delas med konsolideringsspåret).** Supabase Auth i Appen, tabellen `staff_members` + `staff_role`, `has_role()`, migrering av `admin_users` och Appens `users`, borttagning av PIN/SHA-256-inloggning och anon-policyer för berörda tabeller. Klart när: sponsorroller finns, inloggning fungerar, test visar att `anon` inte läser CRM-tabeller.

### Fas 1: databas (MVP)

- **SP-02 Kärntabeller (M).** Enums, `sponsor_orgs`, `sponsor_contacts`, `lead_sources`, `suppressions`, `lead_tips`, `deals`, `stage_config` (+ startvärden), `deal_stage_history`, `sponsor_activities`, `sponsor_tasks`, `sponsor_audit_log`, triggers (updated_at, stage-logg, last_activity, audit), RLS, pgTAP-tester per roll. Beroende: SP-01. Klart när: alla CHECK-regler (nästa steg, förlustorsak) och RLS-tester är gröna.
- **SP-03 Paket och ytor (M).** `packages`, `benefit_catalog`, `package_benefits`, `placements`, `deal_items`, `sponsor_goals`, dubbelbokningsskydd, seed med de fem nivåerna och förmånskatalogen. Beroende: SP-02. Klart när: överbokning av yta nekas i test.
- **SP-04 Offert och avtal (M).** `terms_versions`, `offers`, `offer_lines`/snapshot, `agreements`, `message_templates` + seed med de 12 mallarna (text att granskas), funktion `accept_offer_manual()` som sätter dealen `won` och startar onboarding. Beroende: SP-03.
- **SP-05 Fakturor och leverabler (M).** `invoices`, `invoice_lines`, `payments`, `accounting_sync_log`, `deliverable_types` (+ seed med standardtyper), `deal_deliverables`, funktionen `create_onboarding(deal_id)`, privat bucket `sponsor-assets` och publik `sponsor-public` med snäva storage-policyer. Beroende: SP-04.
- **SP-06 Vyer (S).** `public_sponsors`, `v_sponsor_forecast`, `v_sponsor_funnel`, `v_sponsor_lagging`, `v_sponsor_money`, aggregat för `board_viewer`. Beroende: SP-05.

### Fas 1: data och hemsida

- **SP-07 Importverktyg (L).** Node-skript för de 62 (`data/legacy-sponsors.json`) + CSV-importer med kolumnmappning, torrkörning, dubblettkontroll, `import_batches` och rollback, kvalitetsrapport. Kör mot staging först. Beroende: SP-05. Klart när: rapport visar 62 organisationer/deals, kända fel (Uppvidinge URL, JSC-text) flaggade.
- **SP-17 Hemsidan: byt till `public_sponsors` (S, detta repo).** Ändra `useSponsors` (from-källa), behåll kolumnnamn, ta bort JSON-fallback efter import, typer. Beroende: SP-06, SP-07. Rör endast `src/hooks/useSponsors.ts` och typfilen; `AdminSponsorsPage` tas bort i en egen commit efter cutover.

### Fas 1: Appen (UI), parallellt efter SP-06

- **SP-08 Modulskelett (S).** Routing, navigation "Sponsorer", behörighetsgrind per roll, genererade Supabase-typer, delade komponenter (statusbricka, belopp, ägarväljare).
- **SP-09 Organisationer och kontakter (M).** Lista, sök, dubblettvarning, historik över år, kontakthantering med GDPR-fält.
- **SP-10 Pipeline (L).** Kanban + lista, dealkort, stadiebyte med utgångskrav-dialoger, ägarbyte, "överlåt deals".
- **SP-11 Aktivitetslogg och Min dag (M).** Logga samtal/mejl/möte, obligatoriskt nästa steg, uppgifter med snooze, "Släpar"-vy.
- **SP-12 Paket och förmånskatalog (M).** Admin för paket/matris/ytor/mål, deals val av paket och tillägg.
- **SP-13 Offert och mallar (L).** Offertbyggare, versioner, utskriftsvy/PDF, manuell godkännandelogg med bevis, mallbibliotek med variabelrendering och "använd mall" som loggar.
- **SP-14 Leverabler (M).** Checklista per sponsor, uppladdning med klientvalidering (typ, storlek, upplösning), granska/godkänn/avslå, publiceringsflagga.
- **SP-15 Faktureringsunderlag (M).** Skapa/redigera fakturor och rader, CSV-export, manuell betalstatus, CSV-import av betalningar, finance-vy.
- **SP-16 Dashboard (M).** Vyerna från SP-06, mål, tratt, prognos, släpar, leverans, pengar; personlig vy.
- **SP-18 Automationer v1 (M, SQL + Edge Function).** Triggers/funktioner för uppgifter vid stadiebyte, onboarding, släpar-flagga, förfallna fakturor, nattjobb (pg_cron), daglig sammanställning, förnyelsedeals efter event; idempotens via `rule_key`. Beroende: SP-05.
- **SP-19 GDPR-funktioner (M).** `anonymize_contact`, registerutdrag, spärrlista i UI och i import, gallringsförslag, integritetstext. Beroende: SP-02.
- **SP-20 Mobil och push (M).** Snabb-lägg-till/tipsa-vy, push för uppföljning (återanvänd befintlig push-infrastruktur), PWA/Capacitor-anpassning.

### Fas 2

- **SP-21 Offertlänk (L).** Edge Function `truckmeet-sponsor-offer` (hashad token, utgångstid, hastighetsbegränsning), publik offertsida, klickgodkännande med bevisfält, notiser.
- **SP-22 Sponsorportal (L).** `truckmeet-sponsor-portal` + portalvy för leverabler med validering och påminnelser.
- **SP-23 E-post (L).** Utskick via leverantör, BCC/inkommande per deal, spärrlistekontroll, SPF/DKIM-guide.
- **SP-24 Bokföringsadapter (L).** Betalstatusimport, därefter API-adapter bakom `AccountingAdapter` i `truckmeet-accounting-sync` med utkast-faktura och synklogg.
- **SP-25 Pretix-vouchers (M).** `truckmeet-pretix-vouchers`, kodlista per deal, inlösen tillbaka; Pretix-token endast server-side.
- **SP-26 Sponsorformulär på hemsidan (M).** Edge Function med honeypot/captcha, skapar `lead_tips`/lead.
- **SP-27 Godkännandeflöde (S).** `approval_requests` för rabatt/belopp.
- **SP-28 Logotypbearbetning (M).** Edge Function: validering, webp-varianter, SVG-sanering, publicering.

### Fas 3

- **SP-29 Sponsorrapport/ROI (L).** Rapportsida/PDF per sponsor med besökarsiffror (Pretix), bilder, leveransbevis.
- **SP-30 Prospektlistor och poängsättning (M).** Sparade filter, "Veckans 10", enkel poäng.
- **SP-31 E-signering (M).** Integration med signeringstjänst (BankID) för kommun/stora belopp.
- **SP-32 Ytor på karta (M).** Koppla `placements` till `MapPoi`, visa beläggning.

### Föreslagen leveransordning och milstolpar

1. Vecka 1-2: SP-00, SP-01 (kritisk väg), parallellt skriva SP-02 mot staging.
2. Vecka 3-4: SP-02 till SP-06, SP-07 (import), SP-08.
3. Vecka 4-7: SP-09 till SP-16 parallellt (tre-fyra agenter), SP-18, SP-19.
4. Vecka 7-8: SP-17 (cutover hemsidan), SP-20, rensa gamla `sponsors`/`AdminSponsorsPage`, användartest med två säljare.
5. Därefter fas 2 enligt behov; första förnyelsevågen kan köras redan efter milstolpe 3, med MVP i drift.

Definition av klart för hela MVP: förnyelsedeals för alla importerade sponsorer finns och är tilldelade; en säljare kan från mobilen logga ett samtal på under 30 sekunder; dashboardens siffror stämmer med manuell räkning; `anon` kan bara läsa `public_sponsors`; hemsidans sponsorsida visar samma 62 sponsorer från vyn.
