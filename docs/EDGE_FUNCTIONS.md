# Edge Functions – drift och verifiering

De tre nya funktionerna använder en gemensam Supabase med domänscheman.
Klienten får aldrig en Pretix-token, PIN-hash eller tjänstenyckel. Anonyma
klienter läser fortfarande bara `pub`-vyer. Ingen funktion är driftsatt här.

## Miljövariabler

| Variabel | Funktion | Användning |
| --- | --- | --- |
| `SUPABASE_URL` | Alla | Betrodd intern HTTPS-adress till Supabase-gatewayen. |
| `SUPABASE_SERVICE_ROLE_KEY` | Alla | Serverhemlighet för RPC, Auth Admin och Storage. Aldrig `VITE_*`. |
| `APP_ORIGINS` | PIN, logotyp | Kommaseparerade exakta webborigins, inklusive appens origin. Ingen wildcard. |
| `PIN_PEPPER` | PIN | Slumpad serverhemlighet, minst 32 tecken, separat från databasen. |
| `PIN_TRUSTED_IP_HEADER` | PIN | Header som reverse proxyn **alltid skriver över** med klientens IP. Saknad/ogiltig IP nekas. |
| `LOGO_MAGICK_WASM_PATH` | Logotyp | Lokal sökväg till medpaketerad `magick.wasm` från låst paketversion. |
| `PRETIX_WORKER_SECRET` | Worker | Slumpad intern anropsnyckel, minst 32 tecken. Anropas som `Authorization: Bearer …`. |
| `PRETIX_ALLOWED_BASE_URLS` | Worker | Kommaseparerade exakta tillåtna HTTPS-basadresser, med avslutande `/`. |
| `PRETIX_TOKEN_READ` | Worker | Read-only Pretix-token för API-anrop. |
| `PRETIX_TOKEN_READ_<NAMN>` | Worker | Valfria separata read-tokens. Välj miljövariabelnamn i `ticketing.pretix_events.token_read_key`. |

Skriv inte hemligheter i kommandoradshistorik, svar, felloggar eller repository.
Lägg dem i driftsmiljöns secret-hantering. Worker tillåter endast variabelnamn
som börjar med `PRETIX_TOKEN_READ`; den kan inte hämta godtyckliga secrets via DB.

## `truckmeet-staff-pin-login`

POST-body:

```json
{
  "event_id": "<eventets UUID>",
  "device_secret": "<registrerad enhetshemlighet>",
  "login_code": "<sex tecken A–Z/0–9>",
  "pin": "<sex siffror>"
}
```

Svaret innehåller endast `access_token`, `refresh_token`, `expires_at`.
Misslyckanden ger HTTP 401 och `Fel kod eller PIN`, med minst en sekunds
svarstid. Body begränsas till 4 KiB. Alla svar med session har `no-store`.
Tillåtna origins får CORS/preflight; en begäran utan Origin kan också användas
av den betrodda appen. CORS ersätter inte enhetsverifieringen.

Enheten måste vara inskriven (`enrolled_at`), ha `kind = staff_tablet`, tillhöra
angivet event och sakna `revoked_at`. Enhetens SHA-256-hash används för uppslag.
PIN-hashen finns bara i `private.pin_credentials`. KDF är
**scrypt(HMAC-SHA256(PIN, pepper), slumpat 128-bitars salt)** med N=32768, r=8,
p=1, 32 bytes utdata och 64 MiB maxmem. `crypto.ts` exporterar `hashPin` och
`verifyPin` för betrodd serverprovisionering och tester. Detta ersätter
förslag 06:s bcrypt-val enligt uppdragets uttryckliga krav på scrypt/argon2.
Okänd kod, spärr och äldre hash kör också en scrypt-verifiering.

Stödmigrationens `core.edge_pin_begin/finish/set` är endast körbara av
`service_role`. `private` behöver inte exponeras i PostgREST.

- IP-lås och enhetsradlås reserverar ett misslyckat försök före verifieringen:
  högst 10 misslyckade/pågående försök per enhet/10 minuter och 30 per IP/timme.
  Okända enheter räknas mot IP-budgeten. Budgeten delas mellan alla instanser.
- Högst fem pågående verifieringar per person. Försök löper ut efter två minuter.
  Fem felaktiga PIN-verifieringar spärrar personen i 15 minuter.
- Slutförandet är engångs och kontrollerar hashrotation, aktiva profiler,
  eventkoppling och återkallad enhet igen. Lyckade försök auditeras utan hash/PIN.
- Auth Admin `generate_link` skapar en magiclink som verifieras server-side via
  `/auth/v1/verify`. Funktionen verifierar användar-ID, skuggadress, `kind=staff`
  och eventuell ban innan en session lämnas ut. Ingen e-post skickas.

### Provisionering och sessionsregler

Provisionering sker före inloggningen av en betrodd operatör:

1. Skapa `core.persons`. Skapa ett Auth-konto via Admin API med e-post
   `<person-id>@staff.invalid`, `email_confirm=true`, `app_metadata.kind=staff`
   och **utan lösenord**. Öppen signup ska vara avstängd.
2. Koppla `core.persons.profile_id` till kontot och kontrollera att profilens
   `kind=staff`. Tilldela eventbundna roller via ordinarie behörighetsflöde.
   Grundschemat hindrar staff från roller som kräver MFA.
3. Generera en slumpad funktionärskod och sexsiffrig PIN med CSPRNG. Beräkna
   hash med `hashPin` på servern. Anropa `core.edge_pin_set(p_person,p_event,
   p_code,p_hash)` som tjänsteroll. Visa PIN en gång för personalansvarig.
4. Nya PIN-uppgifter måste skapas även för tidigare bcrypt-rader. Befintliga
   rader har `event_id=null` efter migrationen och kan inte användas innan rotation.
   Vid pepperbyte måste samtliga berörda PIN-uppgifter roteras.

Klienten använder `supabase.auth.setSession`, `sessionStorage` i PIN-läge och
utloggning efter fem minuters inaktivitet. Serverns GoTrue-konfiguration behöver
12 timmars sessionstimebox och lämpligt kort JWT-liv. Funktionen kan inte själv
sätta en timebox för en enskild GoTrue-session. Avslutad personal kräver även
inaktiv profil, Auth-ban och återkallade refresh-sessioner enligt förslag 06.

Proxyn måste ta bort inkommande kopior av den betrodda IP-headern och sätta en
enda verifierad IP, samt begränsa trafik före funktionen. Konfigurera daglig
rensning av `private.auth_attempts` äldre än 30 dagar; stödrader tas bort med
FK-kaskad. Radera utgångna `private.edge_pin_attempts` regelbundet efter avslutad
verifiering. Ingen scheduler eller proxykonfiguration har ändrats av detta jobb.

## `truckmeet-logo-pipeline`

Autentiserad POST med `{ "logo_id": "<UUID>" }`. Skapa först en utkastversion i
`sponsor.sponsor_logo_versions` och ladda upp originalet till den privata
bucketen `sponsor-originals` på:

```text
events/<event-id>/sponsors/<sponsorship-id>/<filnamn>
```

Funktionen läser raden med användarens JWT/RLS och kräver dessutom
`core.has_permission('sponsor.write', event_id)` eller `cms.write`.
Den betrodda processens tjänstenyckel används först därefter för lagring/metadata.

Tillåtna original är SVG, PNG, JPEG och WebP, max 10 MiB. Magic bytes, lagrad
MIME och Storage-MIME måste stämma. Pixelheaders kontrolleras före avkodning:
högst 16 miljoner pixlar och 16000 per sida. Animerad extended WebP avvisas.
SVG rekonstrueras från en konservativ element-/attributlista. Script,
foreignObject, bilder, use, händelsehanterare, CSS och externa referenser tas
bort; DTD, entiteter, trasig XML och dubbla attribut avvisas. SVG behöver
numerisk width/height eller viewBox. Vissa komplexa logotyper behöver levereras
som PNG eller förenklad SVG.

Bildadaptern använder `@imagemagick/magick-wasm@0.0.35`. Originalet konverteras
till PNG, metadata strippas och längsta sidan begränsas till 1600 px utan
uppskalning. Resultatet måste ha längsta sida minst 300 px och vara högst 1 MiB;
annars avvisas det. Det finns ingen automatisk kvalitetsloop för för stora PNG.

Utdata får SHA-256-baserad, immutabel sökväg i `sponsor-public`:

```text
events/<event-id>/sponsors/<sponsorship-id>/<logo-id>-<public-sha256>.png
```

Stödmigrationen utökar sponsorschemats sökvägskrav och lägger till
`public_sha256`; äldre UUID-sökvägar fungerar fortfarande. Originalhash,
publik hash, MIME, bytes, dimensioner och public_path skrivs efter lyckad
upload. Upload använder inte upsert. Vid omförsök verifieras redan lagrade
bytes. Metadata uppdateras endast om raden fortfarande är obearbetat utkast.
Bearbetade versioner återanvänds. Processen publicerar aldrig raden eller CMS-
versionen; ordinarie granskning gäller. En redan publicerad bucket-URL kan
hämtas av den som känner den även innan CMS-publicering, enligt sponsormodellen.

Storage och SQL delar ingen transaktion. Vid avbrott kan en föräldralös rasterfil
finnas kvar; omförsök är säkert. Gallra endast filer som saknar metadatareferens
efter en betryggande väntetid. Bevara originalet privat.

### Bildbibliotek vid driftsättning

Paketets `magick.wasm` måste medfölja deployen som statisk fil, och dess lokala
sökväg sättas i `LOGO_MAGICK_WASM_PATH`. Använd samma paketversion och låsfil.
I Supabase CLI-konfigurationen behövs motsvarande `static_files`-post för den
valda filplaceringen. Ingen WASM-fil är incheckad här. Vid körning hämtas inga
bildbibliotek, original från främmande URL:er eller typsnitt över nätverket.
Verifiera WASM-adaptern med riktiga SVG/PNG/JPEG/WebP-filer före driftsättning.
Sätt hårda minnes-/CPU-gränser för edge-isolaten; pixelkontroll ensam begränsar
inte alla komplexa vektorbilder.

## `truckmeet-pretix-worker`

Intern POST utan body, med worker-hemligheten. Schemalägg exempelvis var tionde
sekund i en betrodd scheduler. Varje anrop schemalägger förfallna jobb med
`integration_schedule_jobs`, claimar **ett** jobb med två minuters lease och
slutför med samma lease-token. Flera instanser kan köras samtidigt. HTTP 200
betyder att körningen hanterat jobbet; kontrollera jobbstatus/integration_log
för resultatet. Ett felaktigt jobb kan ha köats om eller hamnat i dead-letter.

Workern stöder:

- `sync_order`: aktuell order, positioner, tillåtna svar, betalningar,
  återbetalningar och checkins. Bekräftad HTTP 404 skriver tombstone; andra
  HTTP-fel raderar aldrig orderdata. Pretix-hemliga positionstokens sparas inte.
- `sync_checkin`: hämtar positionens order och synkar hela ögonblicksbilden.
- `sync_catalog`, `refresh_quotas`, `sync_vouchers`: kompletta siduppdelade
  ögonblicksbilder, därefter respektive apply-RPC. Inga voucher-koder lagras.
- `poll_orders`, `backfill_orders`: en sida per lease. Sidmarkören skrivs först
  efter applicerade ordrar och giltig lease. Nästa sida fortsätter efter en
  sekund utan att förbruka felbudget. Pollning har en minuts överlapp; backfill
  läser hela katalogen. `reconcile` köar en sådan backfill.
- `refresh_checkin_stats`: räknar från kompletta betalda icke-testordrar,
  filtrerar avbrutna positioner och skriver listaggregat. Per-item-aggregat
  är ännu tomma. Lokala produkteroller och publiceringsval ägs av databasen.

Alla läsanrop reserverar den delade `pretix:read`-budgeten. HTTP 429 pausar den
och respekterar `Retry-After` (sekunder eller HTTP-datum, max sex timmar).
Övriga tillfälliga fel använder SQL-köns exponentiella backoff med jitter och
försöksgräns. HTTP 400/401/403 och ogiltig konfiguration blir permanenta fel.
Svar och jobbloggar innehåller enbart felkoder, aldrig Pretix-body eller token.

En API-instans har 45 sekunders arbetsbudget och tio sekunders timeout per
HTTP-anrop. Kompletta samlingar begränsas till 100 sidor/ca 20000 poster; för
stora samlingar markeras som fel, ingen partiell katalog ersätter läsmodellen.
Responses begränsas till 8 MiB. Basadressen måste finnas i miljöns allowlist;
paginering måste stanna inom samma origin och eventets API-sökväg. Redirects
följs inte, vilket skyddar token mot oavsiktlig vidarebefordran.

`purge_pii` och `send_alert` markeras uttryckligen som `unsupported_job` i
stället för att gissa gallringspolicy eller skicka meddelanden. Bestäm retention
och larmkanal innan de jobbtyperna aktiveras. Reconcile hittar nuvarande ordrar;
redan borttagna ordrar kräver webhook/explicit `sync_order` för tombstone.
Stora kataloger och checkin-statistik behöver senare samma sidvisa resumering
som orderpollningen om de inte ryms inom budgeten.

## Driftsättning och lokala kontroller

Kör först migrationerna till och med `202612080500_edge_support.sql` i en tom
**lokal** stack. Lägg funktionernas konfiguration i deploymiljön. PIN-endpointen
måste kunna nås före användarinloggning; worker använder egen anropshemlighet.
Sätt därför `verify_jwt=false` för de två i funktionernas gatewaykonfiguration.
Logotyp-endpointen behöver användar-JWT och verifierar den även via PostgREST.
Exempel på konfiguration att införliva vid deployment:

```toml
[functions.truckmeet-staff-pin-login]
verify_jwt = false
[functions.truckmeet-pretix-worker]
verify_jwt = false
[functions.truckmeet-logo-pipeline]
verify_jwt = true
# static_files = ["./functions/truckmeet-logo-pipeline/vendor/magick.wasm"]
```

Deploya de tre namngivna funktionerna via ordinarie Supabase-process efter lokal
integrationstestning. Inga deploykommandon, secrets-kommandon eller databas-
anslutningar har körts i detta jobb. Befintlig webhook ändras inte.

```sh
# Nätverk nekas under testerna; inga externa testberoenden används.
cd supabase/functions
deno task test
# Typkontroll: npm-biblioteket måste vara förinstallerat i en offline-cache.
deno task check
```

Obs: Deno kan försöka hämta npm-moduler även vid `check --cached-only` och
`--no-remote`. För garanterat offline typkontroll behövs även nätverksspärr i
körmiljön. En sådan typkontroll i denna körning försökte oavsiktligt hämta det
pinnade bildbiblioteket; inga tjänste-API:er eller databaser kontaktades.

PGlite installeras i en temporär katalog utanför repot, enligt
`supabase/README.md`. Använd lokal tarball/`npm --offline` när nätverk är
förbjudet. Från repots rot, med `PGLITE_DIR` till installationen:

```sh
node supabase/tests/run-pglite.mjs
node supabase/functions/tests/run-pglite.mjs
npm run typecheck
npm run lint
npm run build
```

Verifierat i denna worktree: Deno-enhetstester, Deno-typkontroll av de tre
entrypointsen, samtliga sex migrationer och befintliga 309 PGlite-kontroller,
samt 27 nya edge-kontroller. Frontendens typecheck/lint/build passerar med
befintliga lint- och bundlevarningar. Enhetstesterna använder injicerad
bildrenderare och HTTP-transport. **Riktig WASM-konvertering, GoTrue-sessioner,
Storage, reverse proxy, Pretix-API-kontrakt och deployment är inte
integrationstestade.** PGlite verifierar SQL/grants/RLS och reservlogiken,
men inte parallellitet mellan riktiga Postgres-sessioner eller driftens
Auth/Storage-schema.
