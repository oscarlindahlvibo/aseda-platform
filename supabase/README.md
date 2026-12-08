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
