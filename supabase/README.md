# Lokal Supabase för Åseda Truckmeet

Installera Supabase CLI och starta Docker. Kör från repots rot.

```sh
supabase start
supabase db reset --local
supabase test db
supabase db lint --local --fail-on error
```

`db reset --local` återskapar den lokala databasen och raderar dess innehåll.
Baslinjen förutsätter en tom Supabase-databas. Välj ett eget lokalt projekt och
lediga portar i `config.toml` om en annan Supabase-stack redan använder dem.

Migrationen lägger in roller och behörigheter. Testerna skapar egna användare,
JWT-claims och testdata i en transaktion som rullas tillbaka. Lokal signup är
avstängd. För manuell testning kan operatören skapa en användare via lokal
Studio eller Auth Admin API och sedan köra
`select private.bootstrap_first_admin('<användarens uuid>');` som lokal
databasägare. Superadminrollen träder i kraft först vid `aal2` efter TOTP.

Data-API:t har `pub` som standardschema. Där kan `anon` läsa de publika
vyerna. Domänschemana kräver autentisering och använder RLS. `private` står
utanför Data-API:t. Vyerna i `pub` körs med ägarens läsrätt för att visa
utvalda kolumner och publicerade rader även när bastabellens RLS nekar
anroparen. Eventuella lintfynd om vyernas ägarrätt är därför avsiktliga.

[De äldre migrationerna](legacy-migrations/) är arkiverade. Den befintliga
webbklienten använder fortfarande det gamla schemat `truckmeet` och behöver
byta datakälla i en senare etapp.

## Databastester utan Docker

Kör från repots rot med Node.js 22. Installera PGlite i en temporär katalog
utanför repot och kör sedan sviterna i en lokal minnesdatabas.

```sh
pglite_dir="$(mktemp -d)"
npm install --prefix "$pglite_dir" --no-audit --no-fund @electric-sql/pglite@0.5.8
PGLITE_DIR="$pglite_dir" node supabase/tests/run-pglite.mjs
```

För en helt offline installation kan du ersätta paketnamnet i kommandot
med sökvägen till en lokal `pglite-0.5.8.tgz` och lägga till `--offline`.
Själva testkörningen gör inga nätverksanrop och kräver ingen konfiguration
eller databasanslutning.

Runnern kör SQL-filerna i `migrations/` i filnamnsordning och sedan
`*.test.sql` i `tests/database/`. Den rapporterar status per fil och
returnerar en felkod om en migration, kontroll eller testplan misslyckas.
Kör följande för att verifiera grundsviten separat.

```sh
PGLITE_DIR="$pglite_dir" node supabase/tests/run-pglite.mjs --foundation-only
```

PGlite kör migrationerna, inklusive `pgcrypto`, och testar SQL, RLS,
grants, triggers och constraints. Runnern laddar lokala stubbar för Auth,
Storage och Realtime-publikationen samt ersättningar för de pgTAP-funktioner
som sviterna använder. Kör även `supabase test db` i lokal Supabase när
Docker finns för att verifiera sviterna med den riktiga pgTAP-extensionen
och Supabases lokala databasschema.

## Sponsorer

`202612080100_sponsor_crm.sql` läggs ovanpå grundmigrationen. Sponsormodulen
seedar åtta stadier för nyförsäljning och förnyelse, samt fem nivåer med
startpaket och leveransmallar i befintliga och nya event. Priser och
paketgränser fylls i efter beslut.

- CRM ligger i `sponsor`. Bolag, kontakter och affärer är eventbundna. En
  valfri koppling till `core.organizations` binder ihop samma organisation
  mellan år. En plats i ytinventariet bokas med en `placement_slot` per
  dealrad. En exklusiv yta har en enda plats.
- `sponsor_sales` hanterar CRM inom sitt event. `sponsor.manage` styr
  paket, nivåer och leveransmallar. En CMS-redaktör kan förbereda och skicka
  innehåll till granskning. `sponsor.publish` krävs för godkännande och
  ändringar av en publicering. Eventadministratören kan aktivera fyra ögon
  i `sponsor.sponsor_settings`.
- Flytta affären till `avtal_klart` när bevis för överenskommelsen finns,
  eller godkänn en skickad offert med `sponsor.accept_offer_manual`.
  Triggern anropar `sponsor.on_deal_won(deal_id)`. Ett omförsök returnerar
  samma sponsorskap. Onboarding skapar ett innehållsutkast, avtal,
  leveranser och uppföljningar samt fakturautkast för en kontant affär.
  Om en affär hävs får den granskningsflagga och uppföljningsuppgift.
- Ladda upp original till den privata bucketen `sponsor-originals` under
  `events/<event-id>/sponsors/<sponsorskap-id>/<filnamn>`. En betrodd
  filprocess behöver validera originalet, skapa PNG eller WebP i
  `sponsor-public` och skriva metadata med tjänsterollen. Respektive
  rasterfil får sökvägen
  `events/<event-id>/sponsors/<sponsorskap-id>/<logotypversion-id>.<png|webp>`.
  Publiceraren godkänner logotypen genom att sätta dess status till
  `published`. Bearbetade filer i `sponsor-public` kan hämtas direkt via
  filens URL, så publiceringsdatumet gäller webbens vyer.
- Koppla logotypversionen i `cms.sponsor_versions` och sätt
  `review_state = 'in_review'`. `sponsor.sponsorship_readiness` visar
  blockerande krav på affär, paket, logotyp och leveranser.
  `sponsor.approve_version` kräver angiven `go_live_at`. Använd
  `sponsor.rollback_to_version` för att kopiera en tidigare granskad
  version till ett nytt utkast.
- Hemsidan läser `pub.sponsors`, `pub.sponsor_logos` och
  `pub.sponsor_placements`. Vyerna visar den senaste godkända versionen
  vars publiceringstid har passerat för ett pågående event eller ett
  kommande event som har annonserats. `hidden_at` och `unpublish_at`
  styr när ett sponsorskap tas bort från vyerna. En äldre sponsorsrad
  behöver en kopplad affär och en godkänd version för att visas.

`00_foundation.test.sql` bygger sin sponsorfixtur utifrån de laddade
migrationerna. Med sponsormodulen på plats går fixturen genom onboarding,
godkännande av logotyp och publicering av innehållsversion. Grundsviten
verifierar också att sponsorvyn behåller samma publika kolumner.

## Eventplanering och webbinnehåll

`202612080400_event_planning_and_content.sql` läggs ovanpå grundmigrationen.
Handläggare arbetar mot `event` och `cms` med behörighet per event via
`core.has_permission`. Hemsidan läser `pub`-vyerna.

Migreringen delar versionsprefix med `202612080400_module_integration.sql`.
PGlite kör båda filerna i filnamnsordning. Ge eventmigreringen ett unikt
versionsprefix vid integrationen, före körning med Supabase CLI.

- **Planering.** `event.tasks` har en huvudansvarig, status, prioritet och
  deadline. `task_assignees` lägger till medhjälpare. Koppla vid behov uppgiften
  till en milstolpe och en leverantör. Beroenden av typerna FS, SS och FF
  kan ha en fördröjning i dagar. Databasen stoppar cykler. Checklistor kan
  vara fristående eller kopplade till en uppgift. Databasen registrerar vem
  som bockade av en punkt och när det gjordes.
- **Budget och leverantörer.** Budgetposter grupperas i intäkts- och
  kostnadskategorier. `event.v_budget_line_status` visar planerat,
  åtaget, fakturerat, betalt och prognos i öre. En betald transaktion ingår
  även i åtaget och fakturerat. Kreditposter har negativa belopp.
  Budgetåtkomst kräver AAL2. Leverantörer och avtal ligger i `event` och
  kontaktuppgifterna kräver `vendors.read_contacts`.
- **Program.** `event.program_slots` använder tidsintervall med inkluderad
  start och exkluderat slut. Databasen stoppar överlapp på samma scen eller
  bokning. `event.v_program_conflicts` varnar vid kort ombyggnadstid.
  Publicera med `status = 'published'` och `program.publish`. Ett
  scenbundet pass visas i `pub.program` när både passet och scenen är
  publicerade och eventet har annonserats. Ljudcheckar och ombyggnad är
  interna pass.
- **Karta.** Lägg kartzoner, platser och stråk i `event.site_features` med
  GeoJSON-geometri. `pub.site_maps` visar publicerade kartor och
  `pub.map_pois` visar publicerade objekt på det publika kartlagret.
  Ändring av publicerade kartor och objekt kräver `site.publish`.
- **Ändringslogg.** `audit.log` registrerar aktör, event och ändrade
  fält. Ändringar av leverantörers kontaktfält loggas som en ny revision
  utan kontaktuppgifterna. CMS-versionernas block finns i den skyddade
  versionshistoriken. Budgetrader i loggen kräver även budgetbehörighet
  och AAL2.

### Publicera innehåll från appen

1. Skapa en post i `cms.content_pages` och en språkpost i
   `cms.content_page_locales`. Varje språkpost har en egen slug inom
   eventet och kan publiceras oberoende.
2. Spara innehållet som en ny rad i `cms.content_versions`. En version är
   ett utkast tills appen anropar `cms.submit_content_version(version_id)`.
   Blockformat 1 är en JSON-lista med `type`, `props` och vid behov
   `children` per block. Bildblock kräver alternativtext. Ett fristående
   hero-innehåll består av ett hero-block.
3. En användare med `cms.publish` och AAL2 anropar
   `cms.review_content_version(version_id, godkänn, kommentar)`.
   Vid begärda ändringar skapas en ny version för nästa granskning.
   Sidor och hero-innehåll kräver som standard en annan godkännare än
   författaren. Eventadministratören kan ändra kravet per innehållstyp i
   `cms.content_review_rules`.
4. Anropa `cms.publish_page_locale(version_id)` för att kopiera den
   godkända versionen till `cms.content_published`. En tidigare godkänd
   version kan återpubliceras med samma funktion.
   `cms.unpublish_page_locale(locale_id)` tar bort den publika
   ögonblicksbilden och bevarar historiken.

Hemsidan kan läsa `pub.content`, `pub.content_news`, `pub.faq` och
`pub.hero` för den nya innehållsmodellen. `pub.news` hör till
grundmigrationens äldre nyhetsmodell. Bytet av datakälla i webbklienten,
schemaläggning, länkkontroll och delbara förhandsvisningar återstår.

`40_event_operations.test.sql` och `40_event_content.test.sql` ingår i
hela PGlite-sviten och kontrollerar bland annat eventgränser, RLS,
schemakrockar, budgetutfall, granskning och publik läsåtkomst.
