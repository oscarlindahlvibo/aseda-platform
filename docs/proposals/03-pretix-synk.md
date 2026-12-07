# Förslag 03: Pretix-synk (Pretix <-> Supabase <-> hemsida <-> app)

Status: förslag för beslut. Författad 2026-12-07 av integrationsarkitekt.
Omfattar: biljettshop, order-/kapacitets-/check-in-synk, fordonsregistrering till truckprofiler, Mina sidor, sponsor-/artist-/funktionärsbiljetter, refunds, drift, test, säkerhet, migrering.
Inga filer utöver denna har ändrats och inga anrop har gjorts mot Pretix eller Supabase. Pretix API-fakta nedan är hämtade ur docs.pretix.eu (2026-12-07). Punkter märkta **[verifiera]** ska kontrolleras mot den installerade Pretix-versionen innan kod skrivs.

---

## 0. Sammanfattning

1. **Pretix är sanningen** för biljetter, betalning, refunds, quotas, QR och check-in. Supabase håller en *read model* som aldrig skriver tillbaka ekonomiska fakta. Allt som ändrar pengar/biljetter görs i Pretix (UI eller API via adminfunktion med eget skrivtoken).
2. **Webhook = väckarklocka, inte data.** `truckmeet-pretix-webhook` autentiserar (Basic Auth), sparar råhändelsen idempotent och svarar 200 på millisekunder. En jobbkö i Postgres (`integration_jobs`, `FOR UPDATE SKIP LOCKED`) kör `truckmeet-pretix-worker` som hämtar *aktuellt* tillstånd från Pretix API och skriver read models atomiskt.
3. **Fyra skyddsnät mot missade webhooks:** Pretix egna retry (upp till 3 dygn, kräver bakgrundskö i self-hosted), inkrementell polling var 5:e minut (`modified_since` + `X-Page-Generated`), nattlig avstämning (drift-rapport) och manuell backfill/full resync från appen.
4. **Biljettshop: Pretix-widget i MVP**, men med produktkort, "kvar"-status, släppnedräkning och slutsåld-läge ritade av *vår* sajt från read model (ingen belastning mot Pretix per besökare). Egen checkout via API rekommenderas inte: Pretix har inget publikt varukorgs-API och `POST /orders/` hoppar över försäljningsvalideringar. Dagens `prettix.ts`/`pretix-shop` (finns ej) ersätts av klientkod som öppnar widgeten med förvalda produkter/voucher.
5. **Fordonsregistrering** sker som Pretix-frågor `truck_*` på fordonsbiljetten. Sync skapar `trucks`-rad (status `incomplete`), ägare kopplas via verifierad e-post, publicering kräver **separat valfritt samtycke + moderering**. Lokala redigeringar skyddas mot överskrivning (`overridden_fields`).
6. **Mina sidor:** Supabase Auth e-post/magic link. Åtkomst till order via verifierad e-post = `pretix_orders.email_normalized`. QR/biljettsecret lagras aldrig i läsbar form; PDF och QR hämtas on demand via edge function.
7. **Check-in live i appen:** pretixSCAN skannar, Pretix är sanning. `checkinlists/{id}/status/` pollas var 30:e sekund under eventet + `pretix.event.checkin`-webhooks ger tidsserie. Realtime till appen.
8. **Sponsor-/artist-/funktionärsbiljetter:** egna dolda produkter + quotas i Pretix, utfärdas via vouchers (`block_quota`) eller API-skapade 0-kr-ordrar, spåras i `ticket_grants` kopplat till sponsoravtal. Tvåstegsgodkännande.
9. **Refund/byte/vidareförsäljning:** använd Pretix kundavbokning med avgift + väntelista (kvoten släpps, väntelistan får voucher automatiskt). Egna flöden endast som godkända adminflöden; refund mot Stripe etc. görs i Pretix UI (API-refund är avsedd för `manual`-leverantör).
10. **Drift:** `integration_log`, dead-letter-jobb, hälsovy, larm (e-post + push via appen), heartbeat mot extern övervakning, runbooks.
11. **Säkerhet:** två Pretix-team-tokens (read för synk, write för adminfunktioner), endast som Edge Function-secrets, rotationsrutin. Måste först: **täppa RLS-hål** i befintliga Bolt-migrationer (`admin_crud_orders USING (true)` ger alla inloggade läs-/skrivrätt på alla ordrar; ägare kan sätta `status='approved'` på egen lastbil).
12. **MVP (före biljettsläpp):** punkterna 1-6 + 10-11 + enkel check-in-räknare. Senare: adminflöden för byte/transfer, tidsserie-analys, kundnummer i app, automatiska funktionärsbiljetter.
13. Beslut som krävs: pretix.eu vs self-hosted (rekommendation: **pretix.eu** för första säsongen, design är neutral), gemensam domän för shop, vilka produkter som finns (se avsnitt 20).

---

## 1. Utgångsläge och fynd i nuvarande kod

Läst: `AGENTS.md`, `PRETIX.md`, `DEPLOYMENT_SHARED_SUPABASE.md`, `src/lib/prettix.ts`, `ShopPage`, `AccountPage`, `AdminOrdersPage`, `AdminTrucksPage`, `TruckProfilePage`, Bolt-migrationerna samt gamla Next-koden (`lib/pretix-sync.ts`, `lib/pretix.ts`, webhook-route, `schema.prisma`) ur git-historiken.

| Fynd | Konsekvens |
|---|---|
| `prettix.ts` (stavfel i filnamn) anropar `/functions/v1/pretix-shop?action=items\|cart`, funktionen finns inte. Svaret förväntas ha `tickets[]`, `configured`, `checkoutUrl`. | ShopPage faller tillbaka på `MOCK_TICKETS`. Ska bort/ersättas (avsnitt 11). |
| `pretix_orders` (Bolt) har bara `pretix_order_id,email,name,total,status,payment_status`. Policy `admin_crud_orders ... FOR ALL TO authenticated USING (true)` och `public_read_orders ... TO anon` med e-postclaim. | **Alla inloggade (även vanliga besökare med magic link) kan läsa och ändra alla ordrar.** Måste ersättas före första riktiga order. |
| `trucks`: `owner_update_trucks` låter ägaren uppdatera *alla kolumner*, inkl. `status`, `is_public`, `truck_number`. `admin_update_trucks USING (true)` för alla inloggade. | Ägare kan själv-godkänna sin lastbil; vilken inloggad användare som helst kan godkänna/ändra andras. Moderering är verkningslös tills detta är fixat. |
| `votes`: `anon_insert_votes WITH CHECK (true)`, klient-genererad `voter_hash`. | Utanför detta förslag, men röstning "per biljett" (gamla `TICKET_REQUIRED`) kräver koppling till `pretix_order_positions` (avsnitt 12.6). |
| Foundation-migrationen har Prisma-tabeller i PascalCase (`"PretixOrderReadModel"`, `"TruckProfile"`, `"IntegrationError"`...) *parallellt* med Bolts snake_case-tabeller som frontend faktiskt använder. | Två modeller. Förslag: behåll snake_case (`trucks`, `pretix_orders`, ...), bygg ut dem, och droppa Prisma-tabellerna i en separat migration efter bekräftelse (de är tomma/oanvända). |
| Gamla `syncPretixOrder` raderade och återskapade alla positions vid varje sync, matchade fordonsbiljett via regex på produktnamn (`/lastbil\|truck\|fordon.../`), skickade automatiskt magic link vid `order.placed`, sparade hela råa JSON (`raw`) inkl. svar på alla frågor. | Behåll idén (webhook -> hämta order -> upsert), men: upsert i stället för delete+insert, rollmappning per produkt (inte regex), ingen automatisk e-post, ingen rå-JSON (dataminimering), allowlist på frågor. |
| Gamla webhooken skapade rad `QUEUED` men *ingen worker byggdes*. | Kön och workern är kärnan i detta förslag. |
| `DEPLOYMENT_SHARED_SUPABASE.md`: delad Supabase, Edge Functions ska heta `truckmeet-*`, `PGRST_DB_SCHEMAS` måste inkludera `truckmeet`. | Följs. Delad kod läggs i `supabase/functions/_truckmeet/` (inte `_shared/`, som kan kollidera med andra appar i samma funktionsvolym). |

Appen (barorder) har idag egen PIN-inloggning i tabellen `users` och en edge function `notify-request` (web push + native push). Efter sammanslagningen används Supabase Auth + `admin_users.role`. Detta förslag förutsätter det och återanvänder pushmönstret för larm.

---

## 2. Principer

1. Pretix äger fakta; vi speglar. Skrivningar mot Pretix sker bara från serverfunktioner med roll-kontroll och loggas i `admin_actions`.
2. Webhook är en signal. Data hämtas alltid på nytt med API-token (Pretix egen rekommendation).
3. Alla skrivningar mot read model är idempotenta och ordningsoberoende (hämta senaste tillstånd, upsert, ignorera äldre `last_modified`).
4. Läsare (hemsida, app) pratar bara med Supabase, aldrig Pretix. Pretix belastas av oss i konstant, låg takt oavsett trafik.
5. Dataminimering: vi lagrar bara det vi behöver för funktioner (allowlist), inget betalningsdata, ingen adress/telefon i MVP.
6. Allt som kan misslyckas har en synlig kö, en retry-policy och ett larm.
7. Samma kod ska fungera mot pretix.eu och self-hosted: allt styrs av `pretix_events.base_url` + secrets.

---

## 3. Arkitektur

```
                       Pretix (pretix.eu eller self-hosted)
   Besökare ---------> [widget/checkout iframe]  <--- pretixSCAN (grindar, online/offline)
        |                    |   ^  \
        |                    |   |   \  REST API (Token, read)      REST API (Token, write; endast admin)
        |            webhooks|   |    \                                      ^
        |            (Basic) v   |     v                                     |
        |     +----------------------------+     +----------------+   +-----------------+
        |     | truckmeet-pretix-webhook   |     | truckmeet-     |   | truckmeet-      |
        |     | auth, idempotent insert    |     | pretix-worker  |   | ticket-admin    |
        |     +-------------+--------------+     | (kö, retry,    |   | (vouchers,      |
        |                   |                    |  rate limit)   |   |  grants, transf)|
        |                   v                    +--------+-------+   +--------+--------+
        |        +----------------------+                 |                    |
        |        | Postgres (truckmeet) |<----------------+--------------------+
        |        |  integration_*       |  read models: pretix_events/items/quotas/orders/
        |        |  pretix_* read models|  positions/answers/checkins/vouchers, trucks,
        |        |  trucks, grants      |  checkin_stats_current, ticket_grants
        |        +----+-------------+---+
        |             | PostgREST/RLS|  Realtime
        v             v             v
   Hemsidan (SPA)  Mina sidor   Appen (barorder): admin, moderering, check-in-statistik,
   anon: publika views   truckmeet-account (edge)   biljettöversikt, sponsor-/artistbiljetter
   pg_cron + pg_net ----> enqueue poll/refresh-jobb, anropar worker
```

### 3.1 Edge Functions (alla med prefix `truckmeet-`)

| Funktion | Anropare | Auth | Ansvar |
|---|---|---|---|
| `truckmeet-pretix-webhook` | Pretix | Basic Auth (egen verifiering, `verify_jwt=false`) | Ta emot, validera, spara, köa, svara 200 |
| `truckmeet-pretix-worker` | pg_cron/pg_net, webhook (kick), admin | Delad hemlighet i header (`x-worker-key`) | Köa av jobb, Pretix-anrop, skriv read model |
| `truckmeet-ticket-admin` | App (admin) | Supabase JWT + roll `TICKET_ADMIN`/`EVENT_ADMIN`/`SUPER_ADMIN` | Backfill-trigger, resync order, utfärda vouchers/grants, "öppna i Pretix"-länkar, transfer |
| `truckmeet-account` | Mina sidor | Supabase JWT (verifierad e-post) | Ladda ner biljett-PDF, visa QR, orderlänk, GDPR-export/radering |
| `truckmeet-integration-health` | Extern övervakning, appen | Hemlig token eller admin-JWT | Heartbeat (minimal), detaljerad hälsa, larmutskick |

Övrig logik (moderering, claim av lastbilar, publika views, statistik) ligger som SQL-funktioner/RLS, inte i edge functions, för att minska rörliga delar.

### 3.2 Mappar och namn

```
supabase/
  config.toml                         # [functions.truckmeet-pretix-webhook] verify_jwt = false
  migrations/2026121000xxxx_*.sql     # append-only
  functions/
    _truckmeet/                       # delad kod (ej "_shared")
      pretix-client.ts  rate-limit.ts  log.ts  normalize-order.ts  truck-answers.ts  types.ts
      __fixtures__/*.json  # anonymiserade Pretix-svar
    truckmeet-pretix-webhook/index.ts
    truckmeet-pretix-worker/index.ts
    truckmeet-ticket-admin/index.ts
    truckmeet-account/index.ts
    truckmeet-integration-health/index.ts
```

### 3.3 Viktigt om JWT och webhook-auth (fälla)

Pretix kan bara skicka Basic Auth (användare:lösen i URL:en) och *inga egna headers och ingen HMAC-signatur*. Supabase Edge Functions kräver som standard en JWT i `Authorization`, vilket kolliderar med Basic Auth-headern.

- **Hostad Supabase:** deploya webhooken med `verify_jwt = false` (`supabase functions deploy truckmeet-pretix-webhook --no-verify-jwt`). Funktionen gör egen Basic-verifiering.
- **Self-hosted Supabase:** `main/index.ts` i functions-containern verifierar JWT globalt (`VERIFY_JWT`). Slå inte av det globalt (påverkar övriga appar i den delade stacken). Lös i reverse proxy (nginx/Caddy): egen route `/hooks/pretix/` som (1) gör `auth_basic`/jämför Basic-credentials, (2) ersätter `Authorization` med anon-nyckeln och skickar vidare Basic-värdet i en annan header (`X-Pretix-Basic`), och (3) proxar till `/functions/v1/truckmeet-pretix-webhook`. Funktionen kontrollerar då `X-Pretix-Basic` (djupförsvar, båda lagren).
- Båda varianter: lägg också en lång slumpad path-token i webhook-URL (`.../truckmeet-pretix-webhook/<token>`), roteras tillsammans med lösenordet. Hemligheter i URL kan hamna i åtkomstloggar, så maska path/credentials i proxyloggar.

---

## 4. Pretix-konfiguration

### 4.1 Struktur

- En Pretix-**organizer** (t.ex. `asedatruckmeet`), ett Pretix-**event per år** (`truckmeet-2027`), inte event-serie. Ett separat testevent/-organizer (`truckmeet-test`) för alla experiment (avsnitt 18).
- Egen domän för shopen (`biljetter.asedatruckmeet.se`): bättre förtroende, mindre problem med tredjepartskakor. På pretix.eu är custom domain en tillvalsfunktion **[verifiera]**; self-hosted är det trivialt.
- Produkter (exempel, justeras av arrangören): Besökarbiljett (dag/helg), Fordonsbiljett (utställare/truck, kräver frågor `truck_*`), Tillägg (campingplats, t-shirt), samt **dolda** produkter: Sponsorbiljett, Artistbiljett, Funktionärsbiljett, Pressbiljett (pris 0, `require_voucher` eller dolda, egna quotas).
- Produktmeta: sätt en Pretix *item meta property* `truckmeet_role` (`ticket_visitor|ticket_vehicle|ticket_staff|ticket_sponsor|ticket_artist|ticket_press|addon|merch|other`) om tillgängligt, annars styr vi mappningen i vår tabell `pretix_items.role` (admin sätter i appen). **Lita inte på produktnamn** (gamla regex-lösningen).
- Quotas: en quota per kategori/dag, aldrig delad mellan publik och sponsor/artist/funktionär (annars konkurrerar de om samma kapacitet och "kvar"-räknaren blir fel).
- Väntelista aktiverad på publika produkter (hanterar slutsålt och återsläppta biljetter).
- Kundavbokning: aktivera "kunden får avboka" med avgiftsregler om beslutet blir att tillåta det (avsnitt 15). Namnbyte via orderns sida om Pretix-inställningen tillåter det **[verifiera]**.
- Presale start/slut i Pretix är sanning för släppdatum; vår `events.ticket_sales_open_at` speglas därifrån (read-only i vår UI).

### 4.2 API-tokens (Pretix Team)

| Token | Team-rättigheter | Används av |
|---|---|---|
| `PRETIX_TOKEN_READ` | Se event, ordrar, vouchers, quotas, incheckningslistor, produkter (endast läs) | `truckmeet-pretix-worker`, `truckmeet-account` (nedladdning av biljett kräver orderläsning) |
| `PRETIX_TOKEN_WRITE` | Läs + ändra vouchers, skapa ordrar, ändra ordrar (+ ev. hantera refunds) | enbart `truckmeet-ticket-admin` |

Inga tokens i frontend, i repo eller i DB (gamla `PretixSettings.encryptedApiToken` återinförs inte). Endast `supabase secrets set` / functions-env.

### 4.3 Webhook

Ett webhook på organizer-nivå (Pretix: *Organizer -> Webhooks*), `all_events=false`, `limit_events` = live-eventet (+ testeventet i stage-miljö), mål-URL `https://<supabase-host>/functions/v1/truckmeet-pretix-webhook/<token>` med credentials `https://<user>:<pass>@host/...`. HTTPS med giltigt cert krävs. CSRF/JWT-undantag enligt 3.3.

Prenumerera på (exakta strängar **[verifiera]** i webhook-dialogen; wildcard `*` stöds):

| Händelse (action) | Jobb | Kommentar |
|---|---|---|
| `pretix.event.order.placed`, `.placed.require_approval`, `.approved`, `.denied` | `sync_order` | Approval-flöde om fordonsansökan granskas i Pretix |
| `pretix.event.order.paid`, `.canceled`, `.reactivated`, `.expired`, `.expiry_changed`, `.modified`, `.contact.changed`, `.deleted` | `sync_order` | `deleted` endast testläge: tombstone |
| `pretix.event.order.changed.*` | `sync_order` | Produktbyte, prisändring, positioner |
| `pretix.event.order.payment.confirmed` | `sync_order` | |
| `pretix.event.order.refund.*` (created, created.externally, requested, done, canceled, failed) | `sync_order` | |
| `pretix.event.checkin`, `pretix.event.checkin.reverted` | `sync_checkin` | Payload har `orderposition_id`, `checkin_list` |
| `pretix.event.item.*`, `pretix.event.quota.*`, `pretix.event.changed` | `sync_catalog` (debounce) | Produkt-/kapacitetsändringar |
| `pretix.event.live.activated/deactivated`, `.testmode.*` | `sync_catalog` | Visa/dölj shop |
| `pretix.voucher.added/changed/deleted` | `sync_vouchers` | Inlösen räknas upp |
| Väntelista: added/changed/deleted/voucher assigned | `refresh_quotas` | Väntelistestorlek visas i appen |

Grundformat (Pretix): `{"notification_id": 123, "organizer": "...", "event": "truckmeet-2027", "code": "ABC12", "action": "pretix.event.order.placed"}`; check-in lägger till `orderposition_id`, `checkin_list`. Item-/quota-/event-händelser saknar `code`. Retry: Pretix försöker upp till 3 dygn med exponentiell backoff vid icke-2xx eller timeout (30 s). `410` stänger av webhooken automatiskt (returnera aldrig 410 av misstag). Self-hosted utan Celery-worker => **ingen retry**: pollingen (avsnitt 8) är då ett krav, inte ett tillval. Pretix loggar skickade notifieringar i 30 dagar (användbart vid felsökning).

Testmode-ordrar triggar också webhooks; vi synkar dem med `testmode=true` och exkluderar dem från all statistik och alla publika vyer.

---

## 5. Webhook-mottagare: autentisering, idempotens, snabbt svar

Krav: svara 2xx inom ~1 s oavsett vad worker gör; aldrig tappa en signal; tåla dubbletter och ordningsförvrängning.

```ts
// supabase/functions/truckmeet-pretix-webhook/index.ts  (pseudokod)
import { timingSafeEqual, sha256Hex, adminClient, log } from '../_truckmeet/mod.ts';

const ALLOWED_ORGANIZERS = (Deno.env.get('PRETIX_ALLOWED_ORGANIZERS') ?? '').split(',');
const MAX_BODY = 16 * 1024;

Deno.serve(async (req) => {
  if (req.method !== 'POST') return new Response(null, { status: 405 });

  // 1. Autentisering. Basic (hostad) eller X-Pretix-Basic (self-hosted via proxy). Konstant-tid.
  const header = req.headers.get('x-pretix-basic') ?? req.headers.get('authorization') ?? '';
  const expected = 'Basic ' + btoa(`${Deno.env.get('PRETIX_WEBHOOK_USER')}:${Deno.env.get('PRETIX_WEBHOOK_PASS')}`);
  const pathToken = new URL(req.url).pathname.split('/').pop();
  if (!timingSafeEqual(header, expected) || !timingSafeEqual(pathToken ?? '', Deno.env.get('PRETIX_WEBHOOK_PATH_TOKEN')!)) {
    await log('warn', 'webhook.auth_failed', { ip: req.headers.get('x-forwarded-for') });
    return new Response('Unauthorized', { status: 401 });   // fel konfig syns i Pretix webhooklogg
  }

  // 2. Storlek/format. Permanent felaktigt => 202 + logg (inget retry-regn).
  const raw = await req.text();
  if (raw.length > MAX_BODY) { await log('warn', 'webhook.too_large'); return new Response(null, { status: 202 }); }
  let p; try { p = JSON.parse(raw); } catch { await log('warn', 'webhook.bad_json'); return new Response(null, { status: 202 }); }
  if (!ALLOWED_ORGANIZERS.includes(p.organizer)) { await log('warn', 'webhook.unknown_organizer', { p }); return new Response(null, { status: 202 }); }

  // 3. Idempotensnyckel. notification_id räcker; reserv = hash med 10 s-hink (så att två legitima identiska
  //    incheckningar inte kastas bort för alltid; vi hämtar ändå alltid färskt tillstånd).
  const key = p.notification_id != null
    ? `pretix:${p.organizer}:${p.notification_id}`
    : 'pretix:h:' + await sha256Hex([p.organizer, p.event, p.code, p.action, p.orderposition_id, p.checkin_list, Math.floor(Date.now() / 10_000)].join('|'));

  // 4. Spara + köa i EN transaktion (RPC). Dubblett => duplicate=true, ingen ny kö-rad.
  const { data, error } = await adminClient.rpc('integration_ingest_pretix_webhook', {
    p_key: key, p_notification_id: String(p.notification_id ?? ''), p_action: p.action ?? 'unknown',
    p_organizer: p.organizer, p_event: p.event ?? null, p_code: p.code ?? null,
    p_position_id: p.orderposition_id ?? null, p_checkin_list: p.checkin_list ?? null, p_payload: p,
  });
  if (error) { await log('error', 'webhook.ingest_failed', { error }); return new Response('retry', { status: 500 }); } // Pretix försöker igen

  // 5. Väck workern utan att vänta (cron tar det annars inom en minut).
  EdgeRuntime.waitUntil(fetch(WORKER_URL, { method: 'POST', headers: { 'x-worker-key': WORKER_KEY } }).catch(() => {}));
  return Response.json({ ok: true, duplicate: data?.duplicate ?? false }, { status: 200 });
});
```

`integration_ingest_pretix_webhook` gör `insert ... on conflict (idempotency_key) do nothing`, mappar `action` till jobbtyp (tabell i 4.3) och anropar `integration_enqueue(...)`. Okända actions sparas med status `ignored`.

Rate limit: webhooken är bakom Basic Auth så öppen missbruksyta är liten; lägg ändå ett mjukt tak (t.ex. 50 req/s) i proxyn. Ratelimit på *publika* funktioner beskrivs i 9.3.

---

## 6. Kö, retry och worker

### 6.1 Varför egen kö-tabell

Fungerar identiskt på hostad och self-hosted Supabase, är genomskinlig (SQL-vy över läget), kräver ingen extra extension. (`pgmq` är ett fullgott alternativ om det redan finns installerat; semantiken nedan kan flyttas dit.)

### 6.2 Jobbtyper

`sync_order(event,code)`, `sync_checkin(event,position_id)`, `sync_catalog(event)` (items + variations + questions + quotas + checkinlistor), `refresh_quotas(event)`, `refresh_checkin_stats(event)`, `sync_vouchers(event)`, `poll_orders(event)` (inkrementell), `reconcile(event)` (nattlig), `backfill_orders(event, mode, cursor)`, `purge_pii(event)` (retention), `send_alert(...)`.

Dedupe-nyckel gör att 500 webhooks för samma order under en spurt blir *ett* jobb: `sync_order:<event>:<code>`. Om jobbet redan körs sätts `rerun=true` så att det körs igen efter att det avslutats (annars kan en ändring som kom mitt i missas).

### 6.3 SQL: kö

```sql
SET search_path = truckmeet, public;

CREATE TABLE integration_webhook_events (
  id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  source          text NOT NULL DEFAULT 'pretix',
  idempotency_key text NOT NULL UNIQUE,
  notification_id text,
  action          text NOT NULL,
  organizer       text,
  event_slug      text,
  order_code      text,
  position_id     bigint,
  checkin_list_id bigint,
  payload         jsonb NOT NULL,                      -- ingen PII förväntas; tas bort efter 30 dagar
  status          text NOT NULL DEFAULT 'received'
                  CHECK (status IN ('received','queued','ignored','done','failed')),
  received_at     timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX ON integration_webhook_events (received_at DESC);

CREATE TABLE integration_jobs (
  id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  kind          text NOT NULL,
  pretix_event_id uuid REFERENCES pretix_events(id) ON DELETE CASCADE,
  dedupe_key    text,
  args          jsonb NOT NULL DEFAULT '{}',
  status        text NOT NULL DEFAULT 'pending'
                CHECK (status IN ('pending','running','done','failed','dead')),
  priority      smallint NOT NULL DEFAULT 100,         -- lägre = först; checkin=50, order=100, katalog=150, backfill=300
  attempts      int NOT NULL DEFAULT 0,
  max_attempts  int NOT NULL DEFAULT 8,
  run_after     timestamptz NOT NULL DEFAULT now(),
  locked_by     text,
  locked_until  timestamptz,
  rerun         boolean NOT NULL DEFAULT false,
  last_error    text,
  created_at    timestamptz NOT NULL DEFAULT now(),
  finished_at   timestamptz
);
CREATE UNIQUE INDEX integration_jobs_dedupe ON integration_jobs (dedupe_key) WHERE status IN ('pending','running');
CREATE INDEX integration_jobs_claim ON integration_jobs (priority, run_after) WHERE status IN ('pending','running');

CREATE FUNCTION integration_enqueue(p_kind text, p_event uuid, p_dedupe text, p_args jsonb DEFAULT '{}',
                                    p_priority smallint DEFAULT 100, p_delay interval DEFAULT '0')
RETURNS uuid LANGUAGE sql SECURITY DEFINER SET search_path = truckmeet, public AS $$
  INSERT INTO integration_jobs (kind, pretix_event_id, dedupe_key, args, priority, run_after)
  VALUES (p_kind, p_event, p_dedupe, p_args, p_priority, now() + p_delay)
  ON CONFLICT (dedupe_key) WHERE status IN ('pending','running')
  DO UPDATE SET rerun = (integration_jobs.status = 'running') OR integration_jobs.rerun
  RETURNING id;
$$;

-- Worker hämtar jobb. Utgången lease (kraschad worker) återtas automatiskt.
CREATE FUNCTION integration_claim_jobs(p_worker text, p_limit int, p_lease interval DEFAULT '2 minutes')
RETURNS SETOF integration_jobs LANGUAGE sql SECURITY DEFINER SET search_path = truckmeet, public AS $$
  UPDATE integration_jobs j
     SET status = 'running', locked_by = p_worker, locked_until = now() + p_lease, attempts = j.attempts + 1
   WHERE j.id IN (
     SELECT id FROM integration_jobs
      WHERE (status = 'pending' AND run_after <= now()) OR (status = 'running' AND locked_until < now())
      ORDER BY priority, run_after
      LIMIT p_limit
      FOR UPDATE SKIP LOCKED)
  RETURNING j.*;
$$;

-- Avslut. p_retry_after används vid 429 (räknar inte som försök).
CREATE FUNCTION integration_finish_job(p_id uuid, p_ok boolean, p_error text DEFAULT NULL,
                                       p_retry_after interval DEFAULT NULL, p_permanent boolean DEFAULT false)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = truckmeet, public AS $$
DECLARE j integration_jobs;
BEGIN
  SELECT * INTO j FROM integration_jobs WHERE id = p_id FOR UPDATE;
  IF p_ok THEN
    IF j.rerun THEN
      UPDATE integration_jobs SET status='pending', rerun=false, attempts=0, run_after=now(), locked_by=NULL, locked_until=NULL WHERE id=p_id;
    ELSE
      UPDATE integration_jobs SET status='done', finished_at=now(), locked_by=NULL, locked_until=NULL, last_error=NULL WHERE id=p_id;
    END IF;
  ELSIF p_retry_after IS NOT NULL THEN                       -- throttlad: försök räknas inte
    UPDATE integration_jobs SET status='pending', attempts=GREATEST(attempts-1,0), run_after=now()+p_retry_after,
           locked_by=NULL, locked_until=NULL, last_error=p_error WHERE id=p_id;
  ELSIF p_permanent OR j.attempts >= j.max_attempts THEN
    UPDATE integration_jobs SET status='dead', finished_at=now(), last_error=p_error, locked_by=NULL, locked_until=NULL WHERE id=p_id;
  ELSE                                                       -- 30 s, 2 m, 8 m, 32 m, 2 h, 6 h (tak), med jitter
    UPDATE integration_jobs SET status='pending', last_error=p_error, locked_by=NULL, locked_until=NULL,
           run_after = now() + LEAST(interval '6 hours', interval '30 seconds' * power(4, j.attempts-1)) * (0.8 + random()*0.4)
     WHERE id=p_id;
  END IF;
END $$;
```

Dead-jobb stannar i tabellen, syns i appens hälsosida och kan köas om med ett klick (`integration_requeue_dead(kind?)`).

### 6.4 Worker (pseudokod)

```ts
// truckmeet-pretix-worker/index.ts
Deno.serve(async (req) => {
  if (req.headers.get('x-worker-key') !== WORKER_KEY) return new Response(null, { status: 401 });
  const me = crypto.randomUUID();
  const deadline = Date.now() + 25_000;          // håll marginal mot funktionens tidsgräns
  let handled = 0;

  while (Date.now() < deadline) {
    const { data: jobs } = await db.rpc('integration_claim_jobs', { p_worker: me, p_limit: 5 });
    if (!jobs?.length) break;
    // Max 3 parallella så att vi inte spränger Pretix-budgeten
    await pMap(jobs, 3, async (job) => {
      const t0 = performance.now();
      try {
        await HANDLERS[job.kind](job);           // se nedan
        await db.rpc('integration_finish_job', { p_id: job.id, p_ok: true });
      } catch (e) {
        const c = classify(e);                   // { retryAfterSec?, permanent?, fatalAuth? }
        if (c.fatalAuth) { await alertOnce('pretix.token_rejected'); await pauseWorker(); }   // 401/403 från Pretix
        await db.rpc('integration_finish_job', { p_id: job.id, p_ok: false, p_error: String(e).slice(0, 500),
          p_retry_after: c.retryAfterSec ? `${c.retryAfterSec} seconds` : null, p_permanent: c.permanent });
      } finally { await log('info', 'job.done', { id: job.id, kind: job.kind, ms: performance.now() - t0 }); handled++; }
    });
  }
  // Mer kvar? Kicka oss själva (kedja) i stället för att vänta på cron.
  if (await db.rpc('integration_has_due_jobs')) EdgeRuntime.waitUntil(selfKick());
  return Response.json({ handled });
});

function classify(e) {
  if (e instanceof PretixHttpError) {
    if (e.status === 429) return { retryAfterSec: e.retryAfter ?? 30 };
    if (e.status === 401 || e.status === 403) return { fatalAuth: true };
    if (e.status === 404) return { permanent: false, notFound: true };   // hanteras i handler (tombstone)
    if (e.status >= 500 || e.status === 409) return {};                  // 409 = lås; försök igen
    return { permanent: true };                                          // övriga 4xx = bugg, inte transient
  }
  return {};                                                             // nätverk/timeout => retry
}
```

Handler `sync_order`:

```ts
async function syncOrder(job) {
  const ev = await getPretixEvent(job.pretix_event_id);
  const code = job.args.code;
  let order;
  try {
    order = await pretix(ev).get(`/orders/${code}/`);               // innehåller positions, answers, checkins, payments, refunds, fees
  } catch (e) {
    if (e.status === 404) return await db.rpc('pretix_tombstone_order', { p_event: ev.id, p_code: code });
    throw e;
  }
  // Normalisering + allowlist i TS (testbart), själva skrivningen atomiskt i SQL
  const snap = normalizeOrder(order, { questionAllowlist: await allowedQuestions(ev.id) });
  await db.rpc('pretix_apply_order', { p_event: ev.id, p_snapshot: snap });
  // Bieffekter: fordonsprofiler härleds i samma transaktion i SQL (se 12.2)
}
```

`normalizeOrder` ska acceptera både `question_identifier`/`answer`/`option_identifiers` (ses i dagens API) och den nyare `datafield`-benämningen **[verifiera]** (docs för 2027.1 beskriver "Data fields"/"Questionnaires" och markerar frågeresursen som deprecated). Pinna Pretix-version, kör kontraktstest (avsnitt 18).

Den gamla koden använde `?expand=positions.item`; ordrarnas API-docs beskriver `include`/`exclude`, inte `expand` **[verifiera]**. Hämta katalogen (items) separat i stället (`sync_catalog`), inte via expand.

`pretix_apply_order(p_event, p_snapshot jsonb)` (SQL, en transaktion):
1. `INSERT ... ON CONFLICT (pretix_event_id, pretix_order_id) DO UPDATE ... WHERE pretix_orders.pretix_last_modified <= EXCLUDED.pretix_last_modified` (ignorera äldre).
2. Upsert positioner på `(order_id, pretix_position_id)`; positioner som inte längre finns i snapshoten -> `canceled=true` (aldrig `DELETE`; avbokad position ska kunna spåras och dess lastbilsprofil döljas).
3. Ersätt `pretix_position_answers` för berörda positioner (bara allowlistade identifierare).
4. Ersätt `pretix_checkins` för berörda positioner (så att *reverted* check-in försvinner).
5. Upsert `pretix_payments`/`pretix_refunds` (belopp, status, leverantör; inga kortuppgifter finns heller i API).
6. Härled `trucks` (avsnitt 12.2).
7. Sätt `buyer_user_id`/`owner_id` om ett `auth.users` med samma e-post redan finns (avsnitt 13).

### 6.5 Schemaläggning (pg_cron + pg_net)

```sql
-- Alla cron-jobb köar bara (billigt, idempotent); workern gör jobbet.
SELECT cron.schedule('truckmeet-poll-orders',  '*/5 * * * *',
  $$SELECT truckmeet.integration_enqueue('poll_orders', e.id, 'poll_orders:'||e.id, '{}', 120)
      FROM truckmeet.pretix_events e WHERE e.sync_enabled$$);
SELECT cron.schedule('truckmeet-refresh-quotas', '* * * * *',          -- varje minut; tätare under släpp, se 11.5
  $$SELECT truckmeet.integration_enqueue('refresh_quotas', e.id, 'refresh_quotas:'||e.id, '{}', 80)
      FROM truckmeet.pretix_events e WHERE e.sync_enabled AND truckmeet.is_sales_window(e.id)$$);
SELECT cron.schedule('truckmeet-checkin-stats', '30 seconds',          -- pg_cron >= 1.5 stöder sekundintervall **[verifiera]**, annars 2 x per minut via pg_sleep
  $$SELECT truckmeet.integration_enqueue('refresh_checkin_stats', e.id, 'ci_stats:'||e.id, '{}', 60)
      FROM truckmeet.pretix_events e WHERE e.sync_enabled AND truckmeet.is_event_window(e.id)$$);
SELECT cron.schedule('truckmeet-reconcile', '17 3 * * *',
  $$SELECT truckmeet.integration_enqueue('reconcile', e.id, 'reconcile:'||e.id, '{}', 250) FROM truckmeet.pretix_events e WHERE e.sync_enabled$$);
SELECT cron.schedule('truckmeet-worker-tick', '* * * * *',
  $$SELECT net.http_post(url := 'https://<host>/functions/v1/truckmeet-pretix-worker',
        headers := jsonb_build_object('x-worker-key', (SELECT decrypted_secret FROM vault.decrypted_secrets WHERE name='truckmeet_worker_key')),
        body := '{}'::jsonb)$$);
SELECT cron.schedule('truckmeet-health-check', '*/5 * * * *', $$SELECT truckmeet.integration_health_alerts()$$);
SELECT cron.schedule('truckmeet-retention', '41 2 * * *', $$SELECT truckmeet.integration_retention()$$);
```

pg_cron/pg_net/vault finns i Supabase-imagen; bekräfta att de är aktiverade i den delade instansen.

---

## 7. Rate limiting mot Pretix

- pretix.eu: **360 req/min per organizer och token** (delas av alla våra anrop). Överskridning ger `429` med `Retry-After`; klienter *förväntas* följa det, annars kan API-åtkomst stängas. Self-hosted har ingen standardgräns men egen server har kapacitet.
- Vår budget: **max 200 req/min** totalt för synk (resten reserveras för adminfunktioner och kundernas nedladdningar). Implementeras som token bucket i Postgres, eftersom edge functions är tillståndslösa:

```sql
CREATE TABLE api_rate_buckets (key text PRIMARY KEY, tokens numeric NOT NULL, capacity numeric NOT NULL,
                               refill_per_sec numeric NOT NULL, updated_at timestamptz NOT NULL DEFAULT now());
INSERT INTO api_rate_buckets VALUES ('pretix:read', 200, 200, 200.0/60, now()), ('pretix:write', 40, 40, 40.0/60, now());

-- Returnerar 0 om ok, annars sekunder att vänta.
CREATE FUNCTION take_api_tokens(p_key text, p_n int DEFAULT 1) RETURNS numeric
LANGUAGE plpgsql SECURITY DEFINER SET search_path = truckmeet, public AS $$
DECLARE b api_rate_buckets;
BEGIN
  SELECT * INTO b FROM api_rate_buckets WHERE key = p_key FOR UPDATE;
  b.tokens := LEAST(b.capacity, b.tokens + extract(epoch FROM now() - b.updated_at) * b.refill_per_sec);
  IF b.tokens >= p_n THEN
    UPDATE api_rate_buckets SET tokens = b.tokens - p_n, updated_at = now() WHERE key = p_key; RETURN 0;
  END IF;
  UPDATE api_rate_buckets SET tokens = b.tokens, updated_at = now() WHERE key = p_key;
  RETURN (p_n - b.tokens) / b.refill_per_sec;
END $$;
```

- `PretixClient.request()` anropar `take_api_tokens` före varje HTTP-anrop; om wait > 0 sover den (max några sekunder) eller kastar `Throttled(wait)` => jobbet skjuts upp utan att räkna försök. Vid `429` från Pretix: respektera `Retry-After` och töm bucketen (`UPDATE ... SET tokens = 0`).
- Effektivisering: `quotas/?with_availability=true` ger *alla* quotas i ett anrop; `checkinlists/{id}/status/` ett anrop per lista; order-sync ett anrop per order; paginering via `next`. Kapacitetsberäkning: normal drift < 30 req/min; stora spurter jämnas ut av kön.

---

## 8. Backfill, inkrementell polling och full resync

### 8.1 Inkrementell polling (`poll_orders`, var 5:e minut)

```
hwm = sync_state['orders_hwm:<event>']              # tidsstämpel från förra körningen
GET /orders/?modified_since=<hwm - 2 min>&ordering=last_modified&include_canceled_positions=true
   -> notera svarshuvudet X-Page-Generated på FÖRSTA sidan (Pretix rekommenderar detta för inkrementell synk)
   -> följ `next` till slut; för varje order: köa sync_order (dedupe) ELLER skriv direkt ur listsvaret
spara nytt hwm = X-Page-Generated (från första sidan, inte från "nu")
```
Överlapp på 2 minuter är avsiktligt (idempotent). Self-hosted utan Celery: korta intervallet till 1-2 min under försäljning.

### 8.2 Backfill / full resync (adminfunktion `truckmeet-ticket-admin`, åtgärd `backfill`)

| Läge | Gör | Användning |
|---|---|---|
| `catalog` | Hämtar items, variations, kategorier, quotas, frågor + alternativ, incheckningslistor | Efter att produkter ändrats, första uppstart |
| `orders_all` | Pagina alla ordrar (inkl. avbokade), köa `sync_order` (priority 300) med cursor i `sync_state` (återupptagbar) | Första laddning, efter driftavbrott |
| `orders_since` | Som ovan med `modified_since` | Efter kända avbrott |
| `order` | Resync av en order (admin-knapp "Synka om" i orderlistan) | Support |
| `checkins` | Hämtar positioner per incheckningslista (`/checkinlists/{id}/positions/?has_checkin=true`) | Efter offline-skanning, avstämning |
| `vouchers` | Hämtar alla vouchers | |
| `all` | Ovanstående i ordning | Katastrofåterställning |

Backfill körs med låg prioritet och egen delbudget så att livetrafik går före. Allt är idempotent (upsert), så en avbruten körning kan startas om.

### 8.3 Nattlig avstämning (`reconcile`)

1. `GET /orders/?include=code,last_modified,status,total` (litet svar) och jämför med `pretix_orders`: saknade, föråldrade (`pretix_last_modified` lägre), och ordrar som finns hos oss men inte i Pretix (tombstone).
2. Jämför aggregat: antal betalda positioner per produkt och summa betalt hos oss vs. Pretix (via order-listan) samt `quotas` (paid/pending).
3. Skriv rad i `sync_reconciliation_runs` (`checked`, `missing`, `stale`, `orphan`, `ok boolean`). Avvikelse => köa `sync_order` för varje drift-order + larm om > 0 efter omkörning.

---

## 9. Lokala read models (SQL)

Antaganden: schema `truckmeet`, snake_case, befintliga tabeller `events`, `trucks`, `pretix_orders`, `admin_users`. Migrationerna skrivs som nya tidsstämplade filer (append-only). Nedan är skisser; agenten finslipar typer/index.

### 9.1 Pretix-event, produkter, quotas

```sql
CREATE TABLE pretix_events (
  id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  event_id         uuid REFERENCES events(id) ON DELETE SET NULL,     -- vår event-rad
  label            text NOT NULL,
  mode             text NOT NULL DEFAULT 'live' CHECK (mode IN ('live','test')),
  base_url         text NOT NULL,                                     -- https://pretix.eu eller egen domän
  organizer_slug   text NOT NULL,
  event_slug       text NOT NULL,
  token_read_key   text NOT NULL DEFAULT 'PRETIX_TOKEN_READ',         -- NAMN på secret, aldrig token
  token_write_key  text NOT NULL DEFAULT 'PRETIX_TOKEN_WRITE',
  shop_url         text,                                              -- publik shop-URL (widget)
  presale_start    timestamptz, presale_end timestamptz,
  date_from        timestamptz, date_to timestamptz,
  is_live          boolean NOT NULL DEFAULT false,
  testmode         boolean NOT NULL DEFAULT false,
  sync_enabled     boolean NOT NULL DEFAULT true,
  last_catalog_sync_at timestamptz,
  UNIQUE (organizer_slug, event_slug)
);

CREATE TABLE pretix_items (
  id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  pretix_event_id uuid NOT NULL REFERENCES pretix_events(id) ON DELETE CASCADE,
  pretix_item_id  bigint NOT NULL,
  name            text NOT NULL,                       -- flerspråkigt objekt reduceras: sv -> en -> första
  description     text,
  category_name   text,
  default_price   numeric(12,2) NOT NULL DEFAULT 0,
  currency        text NOT NULL DEFAULT 'SEK',
  tax_rate        numeric(5,2),
  active          boolean NOT NULL DEFAULT true,
  admission       boolean NOT NULL DEFAULT false,
  require_voucher boolean NOT NULL DEFAULT false,
  available_from  timestamptz, available_until timestamptz,
  max_per_order   int,
  sort_order      int NOT NULL DEFAULT 0,
  variations      jsonb NOT NULL DEFAULT '[]',         -- [{id,name,price,active}]
  -- lokala (skrivs aldrig av synk):
  role            text NOT NULL DEFAULT 'other'
                  CHECK (role IN ('ticket_visitor','ticket_vehicle','ticket_staff','ticket_sponsor','ticket_artist','ticket_press','addon','merch','other')),
  public_listed   boolean NOT NULL DEFAULT false,      -- visas på /biljetter
  badge           text,                                -- t.ex. "Populärast"
  synced_at       timestamptz NOT NULL DEFAULT now(),
  UNIQUE (pretix_event_id, pretix_item_id)
);

CREATE TABLE pretix_quotas (
  id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  pretix_event_id uuid NOT NULL REFERENCES pretix_events(id) ON DELETE CASCADE,
  pretix_quota_id bigint NOT NULL,
  name            text NOT NULL,
  size            int,                                  -- NULL = obegränsad
  closed          boolean NOT NULL DEFAULT false,
  close_when_sold_out boolean NOT NULL DEFAULT false,
  item_ids        bigint[] NOT NULL DEFAULT '{}',
  variation_ids   bigint[] NOT NULL DEFAULT '{}',
  -- availability (with_availability=true / availability-endpoint):
  available       boolean,
  available_number int,
  paid_orders     int, pending_orders int, cart_positions int,
  blocking_vouchers int, waiting_list int, exited_orders int,
  availability_synced_at timestamptz,
  UNIQUE (pretix_event_id, pretix_quota_id)
);

-- Publik, avidentifierad status per produkt. Aldrig exakta tal om inte show_exact_remaining=true.
CREATE TABLE ticket_display_settings (
  pretix_event_id uuid PRIMARY KEY REFERENCES pretix_events(id) ON DELETE CASCADE,
  few_left_absolute int NOT NULL DEFAULT 25,            -- "Få kvar" när <= detta ...
  few_left_percent  int NOT NULL DEFAULT 10,            -- ... eller <= så många % av quotastorlek
  show_exact_remaining boolean NOT NULL DEFAULT false,
  countdown_lead_hours int NOT NULL DEFAULT 72
);

CREATE VIEW public_ticket_products AS
SELECT i.id, i.pretix_event_id, i.pretix_item_id, i.name, i.description, i.category_name, i.default_price, i.currency,
       i.variations, i.sort_order, i.badge, i.max_per_order, i.require_voucher, e.shop_url, e.presale_start, e.presale_end,
       CASE
         WHEN NOT e.is_live THEN 'not_live'
         WHEN e.presale_start IS NOT NULL AND now() < e.presale_start THEN 'not_started'
         WHEN e.presale_end   IS NOT NULL AND now() > e.presale_end   THEN 'ended'
         WHEN NOT i.active OR (i.available_until IS NOT NULL AND now() > i.available_until) THEN 'ended'
         WHEN a.min_available IS NOT NULL AND a.min_available <= 0 THEN 'sold_out'
         WHEN a.min_available IS NOT NULL AND (a.min_available <= s.few_left_absolute
              OR (a.size_for_min > 0 AND a.min_available * 100 / a.size_for_min <= s.few_left_percent)) THEN 'few_left'
         ELSE 'available'
       END AS sale_status,
       CASE WHEN s.show_exact_remaining THEN a.min_available END AS remaining
FROM pretix_items i
JOIN pretix_events e ON e.id = i.pretix_event_id
LEFT JOIN ticket_display_settings s ON s.pretix_event_id = e.id
LEFT JOIN LATERAL (                       -- vara tillgänglig = minimum över alla quotas produkten ligger i
  SELECT min(CASE WHEN q.size IS NULL THEN NULL ELSE COALESCE(q.available_number,0) END) AS min_available,
         min(q.size) FILTER (WHERE q.available_number IS NOT NULL) AS size_for_min
  FROM pretix_quotas q WHERE q.pretix_event_id = i.pretix_event_id AND i.pretix_item_id = ANY (q.item_ids)
) a ON true
WHERE i.public_listed AND i.active AND e.is_live OR (i.public_listed AND e.presale_start > now());
-- (vyn ägs av postgres och kringgår RLS med flit; innehåller inga personuppgifter)
GRANT SELECT ON public_ticket_products TO anon, authenticated;
```

Variationer räknas på quota-nivå via `variation_ids`; detaljen läggs i agentens uppgift (quotor kan gälla variation, inte hel produkt).

### 9.2 Ordrar, positioner, svar, betalningar, refunds, check-ins

```sql
-- Befintlig tabell utökas (frontend/AdminOrdersPage använder pretix_order_id/email/name/total/status/payment_status):
ALTER TABLE pretix_orders
  ADD COLUMN IF NOT EXISTS pretix_event_id uuid REFERENCES pretix_events(id) ON DELETE CASCADE,
  ADD COLUMN IF NOT EXISTS status_code text CHECK (status_code IN ('n','p','e','c')),   -- Pretix: pending/paid/expired/canceled
  ADD COLUMN IF NOT EXISTS testmode boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS currency text NOT NULL DEFAULT 'SEK',
  ADD COLUMN IF NOT EXISTS email_normalized text GENERATED ALWAYS AS (lower(btrim(email))) STORED,
  ADD COLUMN IF NOT EXISTS sales_channel text,
  ADD COLUMN IF NOT EXISTS require_approval boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS pretix_last_modified timestamptz,
  ADD COLUMN IF NOT EXISTS cancellation_date timestamptz,
  ADD COLUMN IF NOT EXISTS buyer_user_id uuid,                -- auth.users.id när kopplad
  ADD COLUMN IF NOT EXISTS deleted_in_pretix_at timestamptz,  -- tombstone
  ADD COLUMN IF NOT EXISTS anonymized_at timestamptz;
CREATE UNIQUE INDEX IF NOT EXISTS pretix_orders_event_code ON pretix_orders (pretix_event_id, pretix_order_id);
CREATE INDEX IF NOT EXISTS pretix_orders_email ON pretix_orders (email_normalized);
-- Legacy-kolumnerna status/payment_status uppdateras av pretix_apply_order för bakåtkompatibilitet
-- ('paid'|'pending'|'expired'|'canceled'; payment_status = 'paid' när status_code='p').

CREATE TABLE pretix_order_positions (
  id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  order_id         uuid NOT NULL REFERENCES pretix_orders(id) ON DELETE CASCADE,
  pretix_position_id bigint NOT NULL,                  -- globalt id i Pretix
  positionid       int NOT NULL,                       -- löpnummer i ordern
  item_id          bigint NOT NULL, variation_id bigint,
  price            numeric(12,2) NOT NULL DEFAULT 0,
  canceled         boolean NOT NULL DEFAULT false,
  addon_to         bigint,
  attendee_name    text,
  attendee_email   text,
  voucher_code     text,
  secret_hash      text,                               -- sha256(secret). Själva secret lagras ALDRIG.
  blocked          boolean NOT NULL DEFAULT false,
  valid_from timestamptz, valid_until timestamptz,
  first_checkin_at timestamptz, last_checkin_type text, checked_in boolean NOT NULL DEFAULT false,
  UNIQUE (order_id, pretix_position_id)
);
CREATE INDEX ON pretix_order_positions (item_id);
CREATE INDEX ON pretix_order_positions (attendee_email);

CREATE TABLE pretix_position_answers (                 -- ENDAST allowlistade frågor (dataminimering)
  position_id uuid NOT NULL REFERENCES pretix_order_positions(id) ON DELETE CASCADE,
  question_identifier text NOT NULL,
  answer text,
  option_identifiers text[] NOT NULL DEFAULT '{}',
  PRIMARY KEY (position_id, question_identifier)
);
CREATE TABLE pretix_question_allowlist (               -- admin styr vilka identifierare som får lagras
  pretix_event_id uuid REFERENCES pretix_events(id) ON DELETE CASCADE,
  question_identifier text NOT NULL, purpose text NOT NULL, contains_special_category boolean NOT NULL DEFAULT false,
  PRIMARY KEY (pretix_event_id, question_identifier)
);

CREATE TABLE pretix_payments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), order_id uuid NOT NULL REFERENCES pretix_orders(id) ON DELETE CASCADE,
  pretix_payment_id bigint NOT NULL, provider text, state text, amount numeric(12,2), created_at timestamptz, payment_date timestamptz,
  UNIQUE (order_id, pretix_payment_id));
CREATE TABLE pretix_refunds (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), order_id uuid NOT NULL REFERENCES pretix_orders(id) ON DELETE CASCADE,
  pretix_refund_id bigint NOT NULL, provider text, state text, source text, amount numeric(12,2), created_at timestamptz, execution_date timestamptz,
  UNIQUE (order_id, pretix_refund_id));

CREATE TABLE pretix_checkin_lists (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), pretix_event_id uuid NOT NULL REFERENCES pretix_events(id) ON DELETE CASCADE,
  pretix_list_id bigint NOT NULL, name text NOT NULL, all_products boolean, include_pending boolean,
  allow_multiple_entries boolean, allow_entry_after_exit boolean, role_filter text[],   -- vilka produktroller listan avser
  UNIQUE (pretix_event_id, pretix_list_id));
CREATE TABLE pretix_checkins (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  position_id uuid NOT NULL REFERENCES pretix_order_positions(id) ON DELETE CASCADE,
  pretix_event_id uuid NOT NULL REFERENCES pretix_events(id) ON DELETE CASCADE,
  pretix_list_id bigint NOT NULL, type text NOT NULL CHECK (type IN ('entry','exit')),
  occurred_at timestamptz NOT NULL, gate text, device text, auto_checked_in boolean NOT NULL DEFAULT false,
  UNIQUE (position_id, pretix_list_id, type, occurred_at));
CREATE INDEX ON pretix_checkins (pretix_event_id, occurred_at);

CREATE TABLE checkin_stats_current (                   -- 1 rad per lista, uppdateras ~30 s => Realtime till appen
  pretix_event_id uuid NOT NULL, pretix_list_id bigint NOT NULL,
  checkin_count int NOT NULL, position_count int NOT NULL, inside_count int,
  per_item jsonb NOT NULL DEFAULT '[]', captured_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (pretix_event_id, pretix_list_id));

CREATE TABLE pretix_vouchers (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), pretix_event_id uuid NOT NULL REFERENCES pretix_events(id) ON DELETE CASCADE,
  pretix_voucher_id bigint NOT NULL, code text NOT NULL,                 -- kod = hemlighet; RLS: endast TICKET_ADMIN
  max_usages int NOT NULL DEFAULT 1, redeemed int NOT NULL DEFAULT 0, valid_until timestamptz,
  block_quota boolean, allow_ignore_quota boolean, price_mode text, value numeric(12,2),
  item_id bigint, variation_id bigint, quota_id bigint, tag text, comment text,
  UNIQUE (pretix_event_id, pretix_voucher_id));
```

### 9.3 Intern mjukvaruhyra: loggar, avstämning, sync_state

```sql
CREATE TABLE integration_log (
  id bigserial PRIMARY KEY, at timestamptz NOT NULL DEFAULT now(),
  level text NOT NULL CHECK (level IN ('debug','info','warn','error','critical')),
  kind text NOT NULL,                       -- 'webhook.auth_failed', 'job.done', 'pretix.http', ...
  correlation_id text, job_id uuid, pretix_event_id uuid,
  http_status int, duration_ms int, message text, context jsonb NOT NULL DEFAULT '{}'   -- skrubbad: inga tokens/e-post
);
CREATE INDEX ON integration_log (at DESC); CREATE INDEX ON integration_log (level, at DESC);
CREATE TABLE integration_sync_state (key text PRIMARY KEY, value jsonb NOT NULL, updated_at timestamptz NOT NULL DEFAULT now());
CREATE TABLE sync_reconciliation_runs (id bigserial PRIMARY KEY, pretix_event_id uuid, at timestamptz DEFAULT now(),
  checked int, missing int, stale int, orphan int, quota_mismatch int, ok boolean, details jsonb);
CREATE TABLE integration_alerts (id bigserial PRIMARY KEY, key text NOT NULL, severity text NOT NULL, opened_at timestamptz DEFAULT now(),
  last_sent_at timestamptz, resolved_at timestamptz, message text, UNIQUE (key) );   -- dedupe: ett öppet larm per nyckel
CREATE TABLE admin_actions (id bigserial PRIMARY KEY, at timestamptz DEFAULT now(), actor_user_id uuid NOT NULL, action text NOT NULL,
  target text, request jsonb, result jsonb);   -- varje skrivande Pretix-anrop och varje manuell resync
```

### 9.4 RLS (ersätter dagens öppna policies)

```sql
CREATE FUNCTION truckmeet.has_role(VARIADIC roles text[]) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = truckmeet, public AS $$
  SELECT EXISTS (SELECT 1 FROM admin_users a WHERE a.user_id = auth.uid() AND (a.role = ANY (roles) OR a.role = 'SUPER_ADMIN'))
$$;

ALTER TABLE pretix_orders ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "public_read_orders" ON pretix_orders;
DROP POLICY IF EXISTS "admin_crud_orders"  ON pretix_orders;
CREATE POLICY orders_staff_read ON pretix_orders FOR SELECT TO authenticated
  USING (has_role('EVENT_ADMIN','TICKET_ADMIN'));
CREATE POLICY orders_owner_read ON pretix_orders FOR SELECT TO authenticated
  USING (email_normalized = lower((auth.jwt() ->> 'email')) AND anonymized_at IS NULL AND NOT testmode);
-- Inga INSERT/UPDATE/DELETE-policies: endast service role (edge functions) skriver. Samma mönster för alla pretix_* tabeller.

ALTER TABLE pretix_order_positions ENABLE ROW LEVEL SECURITY;
CREATE POLICY pos_staff_read ON pretix_order_positions FOR SELECT TO authenticated USING (has_role('EVENT_ADMIN','TICKET_ADMIN'));
CREATE POLICY pos_owner_read ON pretix_order_positions FOR SELECT TO authenticated USING (
  EXISTS (SELECT 1 FROM pretix_orders o WHERE o.id = order_id AND o.email_normalized = lower(auth.jwt() ->> 'email'))
  OR lower(attendee_email) = lower(auth.jwt() ->> 'email'));

-- STAFF_READONLY ser bara aggregat (checkin_stats_current, vyer), aldrig namn/e-post.
ALTER TABLE checkin_stats_current ENABLE ROW LEVEL SECURITY;
CREATE POLICY stats_staff_read ON checkin_stats_current FOR SELECT TO authenticated
  USING (has_role('EVENT_ADMIN','TICKET_ADMIN','STAFF_READONLY'));

-- Vouchers och integrationstabeller: endast TICKET_ADMIN/EVENT_ADMIN (läs); logg/jobb: EVENT_ADMIN/SUPER_ADMIN.
```

Förutsätter att Supabase Auth inte tillåter overifierad e-post (bekräftad e-post/OTP krävs) så att `auth.jwt()->>'email'` kan litas på.

---

## 10. Biljettshop på hemsidan

### 10.1 Alternativ

| | A. Pretix-widget (rekommenderas för MVP) | B. Egen shop via API |
|---|---|---|
| Betalning, moms, kvitto, fakturaadress, åldersgränser, bokningslogik | Pretix hanterar allt | Vi måste återimplementera; Pretix har **inget publikt varukorgs-/checkout-API** |
| Vad finns i API:t | - | `POST /orders/` är ett *backend*-API som enligt docs hoppar över bl.a. försäljningsfönster, quota- och prisvalidering och inte tar betalning |
| Kapacitetshantering vid släpp | Pretix reserverar i varukorg (tidsbegränsat), rättvist | Dubbelbokning/överförsäljning-risk om vi pratar förbi shopen |
| Utseende | Kan stylas (CSS-variabler), men iframe-checkout ser ut som Pretix | Full kontroll |
| Underhåll | Låg | Hög, juridiskt och driftmässigt riskfylld |
| Kakor/CSP | Kräver CSP-undantag för Pretix-domän (script/style/connect/frame/img; på pretix.eu även `cdn.pretix.cloud`), `Cross-Origin-Opener-Policy` kan göra betalpopup blank (använd `same-origin-allow-popups` eller `disable-iframe`) | - |

**Beslut:** hybrid. *Presentation* (produktkort, pris, "kvar"-status, countdown, slutsålt, voucher-ruta) byggs i vår SPA från `public_ticket_products`. *Köp* sker alltid i Pretix: knappen anropar `PretixWidget.open(...)`/`<pretix-button>` med förvalda produkter och ev. voucher (syntax för förval av `items` **[verifiera i widgetdokumentationen]**), eller faller tillbaka på direktlänk till `shop_url`. Widgeten bäddas även in som komplett fallback (`<pretix-widget event=...>`) under produktkorten, så sajten fungerar även om vår read model är stale.

Detta innebär: **`pretix-shop` edge function behövs inte** och `src/lib/prettix.ts` (`fetchTickets`, `createCart`) ersätts av `src/lib/tickets.ts` (läs vy + öppna widget).

### 10.2 Varukorg

Klientsidig "korg" i SPA (antal per produkt, max enligt `max_per_order`), utan att reservera något. Vid "Gå till kassan" skickas korgen till Pretix (widget/button), som skapar den *riktiga* reserverade varukorgen. Visa tydligt att priset/tillgängligheten bekräftas i kassan. Sparas i `localStorage`, ingen server.

### 10.3 Vouchers i shopen

Fält "Har du en kod?" -> `PretixWidget.open(shop_url, voucher)` (widgetparametern `voucher`/`disable-vouchers`). Länkar i mejl/QR kan gå direkt till Pretix `.../redeem?voucher=KOD`. Vouchers skapas av adminfunktion (avsnitt 14) och visas aldrig publikt.

### 10.4 "Kvar"-räknare och slutsålt

- Källa: `pretix_quotas` (uppdateras av `refresh_quotas`), exponerad som *status* via `public_ticket_products.sale_status` (`not_started|available|few_left|sold_out|ended|not_live`). Exakta tal bara om `show_exact_remaining=true` (rekommendation: nej, för att inte avslöja kapacitet och för att tal i read model alltid släpar).
- Aktualitet: under släppfönster `refresh_quotas` var 10:e sekund (ett enda anrop `quotas/?with_availability=true` = 6 req/min), annars var minut. Webhooks `order.*`/`quota.*` triggar extra refresh (debounce 5 s). Sajten visar `availability_synced_at`-stämplad status; äldre än 2 min => visa neutralt "Se tillgänglighet i kassan".
- Frontend läser vyn via PostgREST med `anon`-nyckel. Polla 15-20 s (jitter) eller prenumerera via Supabase Realtime på en liten broadcast-tabell `public_ticket_status_changes`. **Besökarna belastar aldrig Pretix.** Lägg CDN-cache (5-10 s) framför `rest/v1/public_ticket_products` om trafiken blir hög.
- Texter: produkt `sold_out` => "Slutsåld" + länk "Ställ dig på väntelistan" (Pretix väntelista via widget). Aldrig döljas helt; kapacitet kan släppas av avbokningar.
- Ärlighet: read model kan visa "tillgänglig" medan Pretix hunnit sälja slut; kassan (Pretix) har sista ordet och meddelar. Formulera som "kan ta slut snabbt", inte som garanti.

### 10.5 Släppnedräkning

- Datum = Pretix `presale_start` (read-only speglat). Tillstånd härleds i vyn/klienten (`ticket_phase`): `announced` -> `countdown` (inom `countdown_lead_hours`) -> `on_sale` -> `few_left` -> `sold_out` -> `ended`. Skriv inte över `events.stage` automatiskt; föreslå i appen ("Biljettsläpp har startat, flytta stage?").
- Klockan: klientens tid kan avvika. Hämta serverstid från svarshuvudet `Date` på ett billigt anrop (eller RPC `now()`), räkna offset, visa nedräkning mot serverns tid. Vid T0 byter knappen läge men *Pretix själv* släpper in först vid sin presale_start, så avvikelser skadar inte.
- Släppkapacitet: Pretix hostad klarar normalt trafiktoppar; **self-hosted kräver kapacitetsplan och lasttest mot egen testinstans** (aldrig mot pretix.eu utan överenskommelse). Pretix har ingen inbyggd virtuell kö; överväg Cloudflare Waiting Room framför shop-domänen vid riktigt stort tryck.

---

## 11. Sekvensdiagram: köp och synk

### 11.1 Köp -> read model -> lastbilsprofil

```
Besökare        Sajt(SPA)       Pretix            webhook-fn       DB(kö+RM)        worker           Pretix API
   | välj biljett  |               |                  |               |               |                 |
   |-------------->| öppna widget->|                  |               |               |                 |
   | betala + svar på truck_*-frågor|                  |               |               |                 |
   |------------------------------>| order.placed/paid |               |               |                 |
   |               |               |--webhook POST--->| Basic ok      |               |                 |
   |               |               |                  |--ingest RPC-->| webhook_event |                 |
   |               |               |<---- 200 --------|   + job(sync_order:ABC12)     |                 |
   |               |               |                  |--kick-------------------------->|                 |
   |               |               |                  |               |<--claim------| GET /orders/ABC12|
   |               |               |                  |               |              |----------------->|
   |               |               |                  |               |              |<-- order+positions+answers+payments
   |               |               |                  |               |<--pretix_apply_order (1 TX): order, positions, answers,
   |               |               |                  |               |    payments, checkins, trucks(incomplete), owner_id om användare finns
   |               |               |                  |               |--finish_job-->|                 |
   | Mina sidor: logga in (magic link) -> ser order + lastbilsprofil (claim via verifierad e-post)       |
```

### 11.2 Missad webhook

```
Pretix --webhook--X (endpoint nere)  ... Pretix retry upp till 3 dygn (om bakgrundskö finns)
pg_cron (5 min) -> poll_orders -> GET /orders/?modified_since=<hwm-2min> -> sync_order för varje ändrad order
natt 03:17 -> reconcile -> drift-rapport -> larm om avvikelse kvarstår
```

---

## 12. Fordonsregistrering -> truckprofiler, moderering och GDPR

### 12.1 Pretix-frågor (identifierare)

Som i `PRETIX.md`: `truck_company, truck_driver, truck_registration, truck_country (typ CC), truck_city, truck_brand, truck_model, truck_model_year (N), truck_engine_type, truck_engine_power, truck_bodywork, truck_vehicle_height, truck_vehicle_length, truck_shirt_size, truck_category, truck_competition_class, truck_description (T), truck_instagram, truck_facebook, truck_website, truck_photographer, truck_public_consent (B)`. Nya:
- `truck_public_registration` (B, valfri): visa registreringsnummer offentligt (default nej; reg.nr kan vara personuppgift).
- `truck_photo_consent` (B, valfri): får arrangören använda bilder/video på sajt och i sociala medier (egen rad, ej buntad).

Pretix-inställningar: frågorna kopplas bara till fordonsprodukten; tvingande: `company|driver|brand|model|registration`; **samtyckesfrågor ska vara icke-obligatoriska** (en obligatorisk boolean i Pretix kräver ikryssning, vilket gör samtycket ofrivilligt och ogiltigt). Samtyckestexten innehåller ändamål, vad som visas, att det kan återkallas i Mina sidor, länk till integritetspolicy. Frågor som kan kräva specialkategorier (t.ex. allergi/kost) ska *inte* allowlistas.

Mappningen identifierare -> kolumn ligger i kod (`_truckmeet/truck-answers.ts`) med överstyrning via `PRETIX_TRUCK_QUESTION_MAP` (som idag).

### 12.2 Härledning till `trucks`

Fordonsposition = position vars produkts `role = 'ticket_vehicle'` (inte regex). Nyckel: `trucks.pretix_position_id` (unik) -> en lastbil per fordonsbiljett (flera per order möjligt). Avbokad position => `status='hidden'`, `is_public=false`.

```sql
ALTER TABLE trucks
  ADD COLUMN IF NOT EXISTS pretix_event_id uuid REFERENCES pretix_events(id),
  ADD COLUMN IF NOT EXISTS pretix_position_id bigint UNIQUE,
  ADD COLUMN IF NOT EXISTS pretix_order_code text,
  ADD COLUMN IF NOT EXISTS source text NOT NULL DEFAULT 'manual' CHECK (source IN ('pretix','manual')),
  ADD COLUMN IF NOT EXISTS overridden_fields text[] NOT NULL DEFAULT '{}',   -- fält ägaren/admin ändrat lokalt; synk rör dem inte
  ADD COLUMN IF NOT EXISTS public_registration boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS public_consent boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS consent_at timestamptz, ADD COLUMN IF NOT EXISTS consent_withdrawn_at timestamptz,
  ADD COLUMN IF NOT EXISTS consent_text_version text,
  ADD COLUMN IF NOT EXISTS moderation_note text, ADD COLUMN IF NOT EXISTS moderated_by uuid, ADD COLUMN IF NOT EXISTS moderated_at timestamptz,
  ADD COLUMN IF NOT EXISTS arrived_at timestamptz,                             -- första incheckning av fordonsbiljetten
  ADD COLUMN IF NOT EXISTS anonymized_at timestamptz;

CREATE TABLE truck_consents (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), truck_id uuid NOT NULL REFERENCES trucks(id) ON DELETE CASCADE,
  scope text NOT NULL CHECK (scope IN ('public_profile','public_registration','photo_use')),
  granted boolean NOT NULL, at timestamptz NOT NULL DEFAULT now(),
  source text NOT NULL CHECK (source IN ('pretix_answer','account','admin')), text_version text,
  evidence jsonb NOT NULL DEFAULT '{}');   -- {order_code, position_id, answer}
CREATE TABLE truck_moderation_log (
  id bigserial PRIMARY KEY, truck_id uuid NOT NULL REFERENCES trucks(id) ON DELETE CASCADE, at timestamptz DEFAULT now(),
  actor_user_id uuid, from_status text, to_status text, reason text, diff jsonb);
```

Synkregler (i `pretix_apply_order`):
1. Skapa rad vid första synk: `status='incomplete'`, `source='pretix'`, ägare = auth-användare med samma e-post (om finns), annars NULL.
2. Skriv fält från svar **endast** om fältet inte finns i `overridden_fields`. Normalisera: trimma, max-längder, strippa HTML, `year_model` heltal 1900-aktuellt år+1, URL: endast `https://`, Instagram-användarnamn -> URL, reg.nr versaler utan mellanslag, landskod -> namn.
3. Lokala fält som synken aldrig rör: `truck_number, area, row, spot, status, main_image_url, moderation_*`, bilder (`truck_images`).
4. Samtycke: `truck_public_consent=true` skapar `truck_consents(granted, source='pretix_answer', evidence)` *om ingen nyare återkallelse finns* (`consent_withdrawn_at IS NULL`). Återkallelse i Mina sidor är bindande tills användaren aktivt samtycker igen; synk får inte återinsätta samtycke.
5. `status`: `incomplete` -> `pending_approval` när (a) pflikt-fält ifyllda, (b) `public_consent = true`, (c) minst en bild finns eller admin avstår kravet. Annars förblir den ofullständig och är ändå synlig för arrangören i appen (för plats/planering).
6. Publik synlighet = `status='approved' AND is_public AND public_consent AND anonymized_at IS NULL`. Trigger tvingar `is_public=false` när `public_consent` blir falsk.

### 12.3 Säkerhetsfix för `trucks` (förutsättning)

```sql
DROP POLICY IF EXISTS owner_update_trucks ON trucks;  DROP POLICY IF EXISTS admin_update_trucks ON trucks;
DROP POLICY IF EXISTS admin_delete_trucks ON trucks;  DROP POLICY IF EXISTS owner_insert_trucks ON trucks;
CREATE POLICY trucks_staff_all ON trucks FOR ALL TO authenticated
  USING (has_role('EVENT_ADMIN','TRUCK_MODERATOR')) WITH CHECK (has_role('EVENT_ADMIN','TRUCK_MODERATOR'));
-- Ägaren skriver inte direkt i tabellen utan via RPC som bara tillåter whitelisted kolumner:
CREATE FUNCTION update_my_truck(p_id uuid, p_patch jsonb) RETURNS trucks LANGUAGE plpgsql SECURITY DEFINER SET search_path = truckmeet, public AS $$
DECLARE t trucks; allowed text[] := ARRAY['company','driver_name','city','country','description','instagram','facebook','website',
  'photographer','engine_type','engine_power','body_type','category','competition_class','brand','model','year_model'];
BEGIN
  SELECT * INTO t FROM trucks WHERE id = p_id AND owner_id = auth.uid() FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'not found'; END IF;
  -- applicera endast nycklar i allowed (dynamisk jsonb_populate_record på filtrerat patch), lägg nycklarna i overridden_fields,
  -- om status = 'approved' och publika fält ändrats: status := 'pending_approval', is_public := false (omgranskning) + logg.
  ...
END $$;
-- Publik läsning via vy med endast publika kolumner (aldrig e-post, ägare, reg.nr om inte public_registration):
CREATE VIEW public_trucks AS
SELECT id, event_id, truck_number, company, driver_name, country, city, brand, model, year_model, engine_type, engine_power, body_type,
       category, competition_class, description, instagram, facebook, website, photographer, main_image_url, area,
       CASE WHEN public_registration THEN reg_number END AS reg_number
FROM trucks WHERE status = 'approved' AND is_public AND public_consent AND anonymized_at IS NULL;
GRANT SELECT ON public_trucks TO anon, authenticated;
-- (driver_name: överväg att visa förnamn/smeknamn; avgör med arrangören. Åkeri/företag är lägre risk än privatperson.)
REVOKE SELECT ON trucks FROM anon;   -- anon ska inte längre ha tabellåtkomst (dagens public_read_trucks tas bort)
```

Frontend (`useTruck`, `TruckProfilePage`, listan) byts till `public_trucks`. Notera att `TruckProfilePage` idag publicerar utan krav på samtycke och röstar med klientgenererad hash: ändras i separat uppgift.

### 12.4 Modereringsflöde (i appen)

```
incomplete --(komplett + samtycke)--> pending_approval --godkänn--> approved  (is_public sätts av moderator)
                                              |--avvisa(+orsak)--> rejected --(ägare ändrar)--> pending_approval
approved --(ägare ändrar publika fält)--> pending_approval (dold tills omgranskning; MVP)  [senare: pending_changes med diff så att gammal version ligger kvar]
approved --(samtycke återkallas)--> hidden (omedelbart, trigger)      any --(moderator)--> hidden
```
Köar i appen: lista "väntar granskning", granska bild + text, en-klicks godkänn/avvisa med fördefinierade orsaker, mejl till ägaren (via befintlig SMTP-väg eller `truckmeet-notify`), allt i `truck_moderation_log`. Roll `TRUCK_MODERATOR`. SLA-mått: ålder på äldsta ärende (syns i hälsovyn).
Bilder laddas upp av ägaren i Mina sidor (Supabase Storage, egen bucket, storleks-/typbegränsning, EXIF-strippning, virusskanning om möjligt), inte via Pretix filfrågor (hostad Pretix returnerar filer bakom autentisering).

### 12.5 GDPR

- **Roller/rättslig grund:** biljettköp/leverans = avtal; publicering av profil, reg.nr och bilder = samtycke (art. 6.1 a) med separata, frivilliga, specifika och återkallelsebara samtycken (inte buntade med köpet); personal/statistik = berättigat intresse. Dokumentera i registerförteckning; personuppgiftsbiträdesavtal med Pretix (pretix.eu tillhandahåller; self-hosted: vi är ansvariga för drift) och Supabase.
- **Dataminimering:** allowlist av frågor (9.2), ingen adress/telefon i MVP, ingen rå-JSON, `secret_hash` i stället för biljettsecret, testordrar utan koppling till personer i publika vyer.
- **Registrerades rättigheter:** Mina sidor -> "Exportera mina data" och "Ta bort min profil" (`truckmeet-account`: sammanställer order/positioner/lastbil/samtycken som JSON; radering = `anonymize_truck` (nollställ personfält, ta bort bilder, `anonymized_at`)). Order- och betaldata i Pretix kan inte raderas fritt (bokföringsunderlag) men kan pseudonymiseras via Pretix *Data shredder*. Runbook för DSR som täcker båda systemen.
- **Synk av radering:** när order raderas/anonymiseras i Pretix ger `GET` 404 eller tomma fält => tombstone/anonymisering lokalt (`pretix_tombstone_order`), lastbil döljs.
- **Retention:** `purge_pii`-jobb: X månader (förslag 12) efter eventslut anonymiseras lastbilars personfält, positioners `attendee_*` och orders `email/name` (aggregat och betalsummor kvarstår). Bokföringsunderlag finns i Pretix/bokföringen och hanteras där (7 år enligt bokföringslagen, **bekräfta med redovisningskonsult**).
- **Barn/minderåriga:** ingen publicering av namn på minderåriga; ålder frågas inte om det inte behövs.
- **Offentlig yta:** reg.nr bara om `public_registration`. Ingen e-post/telefon/ägar-id i publik vy. Bilder med människor: bildsamtycke gäller arrangörens egen bild; profilbilder bör vara på fordonet.

### 12.6 Rösta per biljett (påpekande)

Gamla `TICKET_REQUIRED`: rösträtt = en röst per *betald, ej avbokad* position/order via `ticket_hash = sha256(secret_hash || poll_id)`; kopplas via Mina sidor (inloggad + order). Ej MVP.

---

## 13. Mina sidor: inloggning och koppling till order

- **Auth:** Supabase Auth, e-post OTP/magic link. Konfigurera **egen SMTP** (Supabase standard-SMTP har mycket låg sändningsgräns, vilket havererar under släppdagen), tillåtna redirect-URL:er, generisk bekräftelse ("Om adressen finns får du en länk"; ingen uppräkning av konton), kort giltighet, rate limit per e-post/IP.
- **Ingen automatisk konto-/magic link-utskick vid `order.placed`** (gamla koden gjorde det): oönskade mejl, spamrisk, kostnad. I stället: Pretix orderbekräftelse får en textrad/länk "Komplettera din lastbilsprofil och hantera biljetter: asedatruckmeet.se/konto" (anpassad mailmall i Pretix), och inloggning sker på användarens initiativ.
- **Koppling:** `pretix_orders.email_normalized = lower(auth.jwt()->>'email')` (RLS, avsnitt 9.4) + positioner där `attendee_email` matchar (biljett köpt åt annan). Funktion `claim_my_trucks()` (kallas vid inloggning) sätter `trucks.owner_id = auth.uid()` för fordonspositioner i egna ordrar, där `owner_id IS NULL`. Även `pretix_apply_order` sätter `owner_id` direkt om kontot redan finns. Ägarbyte (säljer ordern vidare) hanteras av admin.
- **Fliken Biljetter** (ersätter placeholder "hanteras av Pretix"): lista positioner (produkt, namn, status: giltig/inchecknad/spärrad/avbokad), knappar:
  - *Ladda ner biljett (PDF)* -> `truckmeet-account` verifierar JWT + ägande, anropar `GET /orderpositions/{id}/download/pdf/` (kan svara 409 "förbereds", 403 "ej tillgänglig"; mappa till vänlig text/retry) och strömmar tillbaka. Cachea inte filen.
  - *Visa QR* -> hämtar positionens `secret` on demand från Pretix och renderar QR i klienten; secret lagras/loggas aldrig.
  - *Hantera order i Pretix* (ändra namn, avboka om tillåtet) -> `truckmeet-account` returnerar orderns kundlänk (`https://<pretix>/<org>/<event>/order/<CODE>/<SECRET>/`), alternativt `POST /orders/{code}/resend_link/` (mejlar länken). Ordersecret är känsligt: exponeras inte i läsbar tabell.
- **Fliken Lastbilar:** profilen (förifylld från Pretix), redigering via `update_my_truck` (12.3), status/orsak vid avvisning, bilduppladdning, samtyckeshantering (återkalla/ge), "Exportera/ta bort mina data".
- **Gäster utan konto:** orderns Pretix-sida (länk i mejl) fungerar alltid; Mina sidor är en bonus, inte ett krav för att komma in på eventet.

---

## 14. Funktionärs-, gratis- och sponsor-/artistbiljetter

### 14.1 Modell

- Egna **dolda produkter** + **egna quotas** (pris 0, `require_voucher` eller ej publika) per kategori: sponsor, artist, funktionär, press, gäst. Då syns de aldrig i butiken, äter inte publik kapacitet och kan räknas separat i incheckningsstatistik.
- Två utfärdandemetoder:
  1. **Voucher** (sponsorer som delar ut själva): en voucher per sponsor, `max_usages = avtalat antal`, `block_quota = true`, begränsad till sponsorproduktens item, `valid_until`, `tag = grant:<id>`, `comment = sponsornamn`. Mottagaren löser in via länk och fyller i eget namn/fordonsfrågor. Bäst när mottagarna inte är kända.
  2. **API-skapad 0-kr-order** (artister, crew, funktionärer med kända namn/e-post): `POST /orders/` med `status: "p"`, `payment_provider: "free"/"manual"`, `positions`, `email`, `send_email: true`, `sales_channel` (t.ex. egen kanal `comp`), `comment`/`api_meta` med vår referens. Obs: detta endpoint validerar mindre än shopen (`force`, quota ignoreras om satt) => vår funktion kontrollerar själv tak mot avtal och quota. Idempotens: skriv `ticket_grants`-raden *först* (status `requested`), skicka eget deterministiskt `code` om Pretix-versionen tillåter det **[verifiera]**, annars upptäck dubbletter via e-post+kommentarsökning innan retry.
- Allt utfärdande går via `truckmeet-ticket-admin` med `PRETIX_TOKEN_WRITE`, kräver roll `TICKET_ADMIN`/`EVENT_ADMIN`, loggas i `admin_actions`.

### 14.2 SQL

```sql
CREATE TABLE ticket_grants (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  pretix_event_id uuid NOT NULL REFERENCES pretix_events(id),
  kind text NOT NULL CHECK (kind IN ('sponsor','artist','staff','press','guest','other')),
  counterpart_type text NOT NULL CHECK (counterpart_type IN ('sponsor_agreement','artist','schedule_person','manual')),
  counterpart_id uuid,                                  -- sponsoravtal / artist / schedule_people.id (löst id tills tabellerna flyttats in)
  pretix_item_id bigint NOT NULL,
  quantity int NOT NULL CHECK (quantity > 0),
  method text NOT NULL CHECK (method IN ('voucher','order')),
  recipient_name text, recipient_email text,            -- vid order-metoden
  pretix_voucher_id bigint, pretix_order_code text,
  status text NOT NULL DEFAULT 'planned' CHECK (status IN ('planned','approved','issued','partially_redeemed','redeemed','revoked','failed')),
  idempotency_key text NOT NULL UNIQUE,                 -- t.ex. 'sponsor_agreement:<id>:<item>:<n>'
  requested_by uuid, approved_by uuid, created_at timestamptz DEFAULT now(), issued_at timestamptz, notes text);

-- Avtalat vs utfärdat vs inlöst per sponsor (för sponsorvyn i appen)
CREATE VIEW sponsor_ticket_overview AS
SELECT g.counterpart_id AS sponsor_agreement_id, sum(g.quantity) FILTER (WHERE g.status <> 'revoked') AS granted,
       COALESCE(sum(v.redeemed),0) AS redeemed_vouchers, count(o.id) FILTER (WHERE g.method='order') AS issued_orders
FROM ticket_grants g
LEFT JOIN pretix_vouchers v ON v.pretix_voucher_id = g.pretix_voucher_id AND v.pretix_event_id = g.pretix_event_id
LEFT JOIN pretix_orders o ON o.pretix_order_id = g.pretix_order_code AND o.pretix_event_id = g.pretix_event_id
WHERE g.kind = 'sponsor' GROUP BY g.counterpart_id;
```

Trigger/funktion `ticket_grants_enforce_cap()`: summan av aktiva grants per `counterpart` får inte överstiga avtalets `included_tickets` (fält som sponsoravtalsmodulen i appen ska ha) utan att en `override_reason` + `approved_by` sätts.

### 14.3 Flöde

```
Sponsoravtal (app) -> "Biljetter ingår: N" -> [Skapa grant] (planned)
TICKET_ADMIN godkänner (approved)  <- tvåstegsregel: skapare != godkännare (konfig)
truckmeet-ticket-admin: voucher.batch_create (eller POST /orders) -> grant.issued (voucher-id/ordercode sparas)
Sponsorn får länk/koder via mejl från appen (kod visas bara för TICKET_ADMIN)
Inlösen -> Pretix webhook voucher.changed / order.placed -> sync -> grants.status partially_redeemed/redeemed
Sponsorvyn: avtalat N | utfärdat N | inlöst X | incheckat Y
Avtal ändras/avslutas -> revoke: voucher.valid_until=nu / avboka 0-kr-order (admin-bekräftat)
```

### 14.4 Funktionärer

`schedule_people`/personal i appen (bekräftade pass) -> skapa `grant(kind='staff', counterpart_type='schedule_person')` + 0-kr-order med funktionärsprodukt, mejl från Pretix. Dra tillbaka när personen tas bort. Funktionärer räknas in i "på plats" men ej i publik försäljningsstatistik (`role`-filter). Personalliggaren i appen förblir egen sanning för arbetad tid; Pretix check-in avser inpassering.

---

## 15. Refunds, byte och vidareförsäljning

| Behov | Rekommenderat flöde | Vår roll |
|---|---|---|
| Kund vill avboka | Pretix kundavbokning (aktiveras, avgiftsregler enligt villkor) eller adminavbokning i Pretix. Refund går via betalleverantören från Pretix UI. | Speglar `pretix_refunds`/orderstatus; visar status i Mina sidor. Ingen egen refund-kod. |
| Refund via kortbetalning/Swish | Gör i Pretix UI. API `POST /refunds/` är enligt docs främst avsett för `manual`-leverantör och kontrollerar inte belopp. | "Öppna i Pretix"-länk (`/control/event/<org>/<event>/orders/<CODE>/`) på orderraden i appen. |
| Biljetten ska säljas vidare | Avboka -> kvoten frigörs -> **Pretix väntelista** tilldelar voucher automatiskt (om inställd). Ändringsavgift = `cancellation_fee` på `mark_canceled` (betald order behålls med avgiftsposition) + refund av resten manuellt. | Visa väntelistestorlek i appen; läs resultat via sync. |
| Namnbyte/överlåtelse | Låt kunden ändra deltagarnamn på orderns sida om Pretix tillåter det; för QR-säkerhet vid vidareförsäljning: regenerera secret (`regenerate_secrets` **[verifiera finns i installerad version]**) så att gammal QR dör. | Adminfunktion `transfer` (senare): ändrar `attendee_name/email` via `POST /orders/{code}/change/` (`patch_positions`), regenererar secret, loggar. |
| Byte produkt (t.ex. dag -> helg) | Adminflöde via `orders/{code}/change/` (prisdifferens betalas/återbetalas i Pretix) eller avboka + ny voucher (`price_mode=set`, `allow_ignore_quota=true` enligt PRETIX.md) | Godkänt adminflöde i appen med motivering, två-stegs godkännande, alltid logg. Aldrig fri kundändring. |
| Ångerrätt | Evenemangsbiljetter med bestämd tidpunkt har normalt undantag från ångerrätt vid distansköp **[juridisk bekräftelse]**; skriv i villkoren. | Texter i shop/Mina sidor. |

Beslut som arrangören behöver ta: avbokningsfönster och avgift, om vidareförsäljning ska vara tillåten alls, namnbindning på biljetter. Tekniken stödjer alla varianter; MVP = endast deep links och väntelista.

---

## 16. Check-in och live-statistik i appen

- **Skanning:** pretixSCAN (Android/iOS/desktop **[verifiera plattformar]**) mot Pretix, online- eller offline-läge med synk. Skannerenheter provisioneras i Pretix (Devices). Appen (barorder) gör **ingen** inpassering i MVP; statistik och uppslag bara. (Senare: uppslag "är denna biljett incheckad?" för support, via `pretix_checkins`.)
- **Check-in-listor:** minst en per kategori (publik, fordon, funktionär/artist) med `allow_multiple_entries=false` för publik. Listorna speglas i `pretix_checkin_lists`.
- **Datakällor:**
  1. Polling `GET /checkinlists/{id}/status/` var 30:e sekund under eventfönstret -> `checkin_stats_current` (`checkin_count`, `position_count`, `inside_count`, per produkt). Billigt och robust, påverkas inte av webhookstormar.
  2. Webhook `pretix.event.checkin` / `.checkin.reverted` -> `sync_checkin(position_id)`: `GET /orderpositions/{id}/` och ersätt positionens `pretix_checkins` (så att reverted slår igenom). Ger tidsserie (ankomster per 5 min, per grind/enhet) och sätter `trucks.arrived_at` för fordonsposition. Offline-skannare laddar upp i klump => webhookspurter; dedupe-nyckeln `sync_checkin:<pos>` och prioritet 50 gör det hanterbart. Vid mycket hög takt: fall tillbaka på `poll` av `positions/?has_checkin=true` sorterat på `last_checked_in`.
- **Realtime:** appen prenumererar på `checkin_stats_current` (Supabase Realtime, RLS tillåter `STAFF_READONLY` att se aggregat). Dashboard: totalt inne/incheckade av sålda, per produkt, per timme (RPC `checkin_timeseries(event, bucket)`), per grind, no-show-prognos, lastbilar på plats vs anmälda, "senaste incheckningar" (anonymiserat, utan namn för vanlig personal).
- **Datakvalitet:** visa `captured_at`; om äldre än 90 s under eventet => varna "statistik släpar" (larm till admin). Räkna aldrig testorder (`testmode`).
- **Avstämning dag-efter:** `backfill checkins` + reconcile jämför Pretix totalsiffror med vår tidsserie.

```
pretixSCAN -> Pretix (check-in sparas) --webhook checkin--> webhook-fn -> kö(sync_checkin) -> worker -> GET position -> pretix_checkins
cron 30s -> refresh_checkin_stats -> GET checkinlists/{id}/status/ -> checkin_stats_current (UPSERT) --Realtime--> App dashboard
```

---

## 17. Felhantering och driftövervakning

### 17.1 Felklasser

| Fel | Hantering |
|---|---|
| Pretix 5xx/timeout/nät | Retry med backoff (6.3), larm efter 3:e misslyckade försök i rad per jobbtyp |
| 429 | Respektera `Retry-After`, räknas inte som försök, tömmer token bucket |
| 401/403 från Pretix | **Kritiskt larm direkt**, pausa workern (token återkallad/fel behörighet) |
| 404 order | Tombstone (raderad/test) |
| 409 (lås/fil förbereds) | Retry kort |
| Okänd/ändrad payload (schemadrift) | `normalizeOrder` loggar `schema_warning` med fältnamn, skriver det den förstår, jobb `done` men larm "schemadrift"; kontraktstest fångar före release |
| Dead job (8 försök) | Stannar i kön, syns i appen, larm, manuell requeue |
| Webhook-auth fel | Loggas (utan secret), räknas; > N/min => larm (trolig felkonfig eller angrepp) |

### 17.2 Hälsovy och larm

`integration_health` (SQL-vy): ålder på äldsta pending-jobb, antal `dead`, senaste lyckade webhook/poll/quota/check-in-refresh, p95 jobbtid, `429`-andel, senaste reconcile-resultat, antal ordrar med `pretix_last_modified` äldre än Pretix, antal lastbilar i `pending_approval` och ålder. `truckmeet-integration-health` exponerar den (admin) + en minimal publik heartbeat (`{ok:true}` om kön lever) för extern övervakning (UptimeRobot/Healthchecks.io). Dessutom *döda-mans-larm*: om ingen order-poll lyckats på 15 min under försäljning.

Larmregler (pg_cron var 5:e minut, `integration_alerts` dedupar; skickas till e-post och som push via appens befintliga pushmönster från `notify-request`):

| Nyckel | Villkor | Allvarlighet |
|---|---|---|
| `queue.stale` | äldsta pending > 5 min (> 60 s under släpp) | hög |
| `jobs.dead` | dead > 0 | hög |
| `pretix.auth` | 401/403 | kritisk |
| `quota.stale` | `availability_synced_at` > 2 min under försäljning | hög |
| `poll.stale` | ingen lyckad poll > 15 min | hög |
| `webhook.silent` | polling hittar ändringar men inga webhooks på 30 min | medel (webhook trasig?) |
| `reconcile.drift` | drift kvarstår efter omkörning | medel |
| `checkin.stale` | `captured_at` > 90 s under event | hög |
| `moderation.backlog` | pending_approval äldre än 48 h | låg |

Loggretention: `integration_log` 90 dagar (debug 7), `integration_webhook_events.payload` nollas efter 30 dagar, `jobs` done raderas efter 14 dagar. Logga aldrig tokens, Authorization-headers, e-post, ordersecret; skrubb i `log()`.

### 17.3 Runbooks (korta, i `docs/runbooks/` av agent)

Pretix nere under släpp; webhook slutar komma; dead jobs; token roterad/läckt; resync efter avbrott; "kvar-räknaren stämmer inte"; DSR-ärende; pretixSCAN offline-sync efter eventet; byte av Pretix-instans.

---

## 18. Testning

- **Pretix-testläge:** (a) separat event `truckmeet-test` med `testmode` (ordrar får `testmode=true`, betalleverantörer i testläge, t.ex. Stripe testnycklar), (b) helst separat organizer + separat team-token + separat Supabase-miljö (staging) så att produktionsdata aldrig blandas. Delad Supabase gör att staging bör vara eget projekt/schema `truckmeet_staging` **[beslut]**.
- **Enhetstester (Deno):** `normalizeOrder`, `truck-answers` (tomma/skadliga värden, URL/årsfel, HTML), mappning action->jobb, klassificering av fel, backoff-beräkning, idempotensnyckel.
- **Mockar:** `PretixClient` tar injicerbar `fetch`; fixtures (`__fixtures__/order_paid.json`, `order_multi_position.json`, `order_canceled.json`, `checkin_status.json`, `quotas.json`, `429.json`) är anonymiserade, hämtade från testeventet. Contract-test (nattlig CI-körning, endast läs) mot testorganizern verifierar att fältnamn vi förlitar oss på finns kvar (skydd mot Pretix-uppgraderingar, speciellt `question_identifier` vs `datafield`).
- **Databastester (pgTAP eller SQL-skript):** idempotens (samma snapshot två gånger = samma tillstånd), äldre `last_modified` skriver inte över, avbokad position -> lastbil dold, `overridden_fields` respekteras, samtycke återkallat stannar återkallat efter resync, RLS (anon/inloggad besökare/moderator/ticketadmin kan/inte kan), claim_my_trucks.
- **Integrationstest:** webhook-simulator (skript som POSTar nyttolaster med Basic Auth, dubbletter, felordning, trasig JSON) mot lokal `supabase start`; verifiera 200/idempotens/kö.
- **Kaos/regression:** stäng av webhooken en timme -> verifiera att polling tar igen; döda worker mitt i jobb -> lease löper ut och jobbet tas om; Pretix returnerar 429/500 -> backoff.
- **Lasttest:** mot *våra* publika vyer (k6) för att simulera släpptrafik; mot Pretix endast self-hosted testinstans.
- **Repetition (dress rehearsal) före släpp:** full flödesrepetition i testläge: köp, avbokning, voucher, fordonsregistrering -> profil -> moderering -> publicering, incheckning med pretixSCAN-testenhet, offline-sync.

---

## 19. Säkerhet för API-token och integrationer

1. **Minsta behörighet, två tokens** (4.2). Skrivtoken endast i `truckmeet-ticket-admin`.
2. **Secrets:** `supabase secrets set` (hostad) eller functions-env/secret-fil (self-hosted); aldrig i repo, `VITE_*`, DB-kolumner eller loggar. Gamla `PretixSettings.encryptedApiToken`-idén återinförs inte. `service_role`-nyckeln används endast i edge functions.
3. **Rotation:** Pretix tillåter flera tokens per team: skapa ny -> `secrets set` -> deploya -> verifiera hälsa -> återkalla gammal. Rutin var 6:e månad och vid personalbyte; vid misstänkt läcka direkt. Webhook-credentials + path-token roteras genom att ändra URL i Pretix och funktionens env i samma fönster.
4. **Auktorisering i server:** varje adminfunktion verifierar JWT, slår upp roll i `admin_users` med service-klient och nekar annars; klientens `isAdmin` är bara UI. CORS begränsas till sajtens och appens origin.
5. **Webhook:** Basic Auth + path-token + konstant-tidsjämförelse + storleksgräns + organizer-allowlist + inget förtroende för payloadens innehåll (alltid refetch).
6. **Datasäkerhet:** biljettsecret/ordersecret aldrig i läsbara tabeller, endast on-demand via autentiserad funktion; voucherkoder bara för `TICKET_ADMIN`; PII i loggar skrubbad.
7. **Nätverk:** self-hosted Pretix kan begränsa API-åtkomst per källa (reverse proxy); hostad har inga IP-allowlists, så kompensera med minimal token-behörighet och larm på ovanlig användning.
8. **Utfärdande-skydd:** tvåstegsgodkännande, kvoter per avtal, daglig tak på antal grants per användare, `admin_actions` med oföränderlig logg.
9. **Missbruk på publika ytor:** rate limit för anon (nedan), generiska svar vid inloggning, Turnstile/hCaptcha på formulär som skickar e-post, Supabase Auth egna gränser + egen SMTP.

Ratelimiter för publika/inloggade funktioner (`truckmeet-account`): samma bucketmönster per `user_id` (nedladdning 10/min) och per IP för oautentiserat; fast fönsterräknare i tabell `rate_limits(key, window_start, count)` + proxylager (nginx `limit_req` / Cloudflare). Webhooken har eget tak (5).

---

## 20. Migrering

1. **Förberedelse (ingen live-trafik än):** besluta Pretix-miljö; skapa organizer/event/teams/tokens; konfigurera produkter, quotas, frågor `truck_*`, check-in-listor, webhooks mot staging. Ingen produktion finns att migrera: varken app eller hemsida är i drift, och `pretix_orders` är tom (verifiera `SELECT count(*)`).
2. **Databas (migrationer, i ordning):**
   - M1: RLS-härdning för `pretix_orders`, `trucks`, `truck_images`, `votes` (avsnitt 9.4, 12.3) + `has_role`.
   - M2: nya `pretix_*`-tabeller, `integration_*`, `ticket_grants`, vyer, RPC:er, cron (avsnitt 6, 7, 9, 14).
   - M3: `trucks`/`pretix_orders` kolumnutökning, `truck_consents`, moderering.
   - M4 (efter bekräftelse): `DROP` av oanvända Prisma-tabeller (`"PretixOrderReadModel"`, `"PretixOrderPositionReadModel"`, `"UserOrderLink"`, `"PretixWebhookEvent"`, `"IntegrationError"`, `"PretixSettings"`, `"TruckProfile"` ...) och `src` städas.
3. **Edge functions:** införs bakom feature-flagga (`pretix_events.sync_enabled=false` tills klart). Kör `backfill all` mot testevent, jämför med Pretix (reconcile = 0 avvikelser).
4. **Frontend (hemsidan):** `ShopPage` byts från `fetchTickets/createCart` till `public_ticket_products` + widget; `AccountPage` får riktiga biljettlistan och lastbilsprofiler via `public_trucks`/RPC; `prettix.ts` tas bort. Admin-sidorna (`AdminOrdersPage`, `AdminTrucksPage`) bygger inte vidare här: de flyttas till appen (enligt `AGENTS.md`), där orderlista/lastbilsmoderering/grants/statistik/hälsa implementeras mot samma tabeller. `AdminOrdersPage` får tills vidare fortsätta läsa `pretix_orders` (bakåtkompatibla kolumner behålls), men *bara* med nya RLS.
5. **Appen:** samma Supabase; Supabase Auth + `admin_users.role`; nya moduler: biljettöversikt/orderlista med "Öppna i Pretix", lastbilsmoderering, sponsor-/artist-/funktionärsbiljetter, check-in-dashboard (Realtime), integrationshälsa. Barorders egen PIN-inloggning ersätts först (se `AGENTS.md` plan steg 2), annars saknas säker rollstyrning för dessa vyer.
6. **Go-live:** (a) cutover-checklista: tokens/webhook i prod, `PGRST_DB_SCHEMAS` inkluderar `truckmeet`, cron aktivt, larm testade, SMTP satt; (b) mjuk lansering med testköp i live-läge (liten egen order, avbokas/refundas); (c) `presale_start` sätts sist; (d) bevakning dygnet runt under släppet (dashboards: kö-ålder, quota-ålder).
7. **Säsongsbyte (nästa år):** nytt Pretix-event + ny `pretix_events`-rad; gamla års data anonymiseras via retention; produkter kopieras med Pretix "Klona event".
8. **Rollback:** synken är additiv och skrivskyddad mot Pretix (förutom adminfunktioner), så rollback = `sync_enabled=false` + återgå till direktlänk/widget; read model kan alltid byggas om via backfill.

---

## 21. MVP vs senare

**MVP (måste finnas innan biljettsläpp):**
- RLS-härdning (M1) och stängning av admin-signup (befintlig risk 1).
- Pretix-konfiguration, tokens, webhook (+ proxy-lösning), kö, worker, `sync_catalog`, `sync_order`, `poll_orders`, `refresh_quotas`, backfill `all`, reconcile enkel version.
- Read models: events, items, quotas, orders, positions, answers, payments (minimal), refunds (minimal).
- Hemsidan: produktkort + status (`available/few_left/sold_out/not_started`) + countdown + widget/voucher-ruta; `prettix.ts` borttagen.
- Fordonsprofiler: härledning, allowlist, samtycke, moderering (grundläggande), `public_trucks`.
- Mina sidor: magic link, biljettlista, PDF-nedladdning, lastbilsredigering via RPC, återkalla samtycke.
- Larm för kö/dead/token, hälsovy, integrationslogg, runbooks (kort).
- Tester: enhets-, DB-, webhook-simulering, generalrepetition.

**Senare (prioritetsordning):**
1. Check-in-dashboard live (polling + Realtime) och tidsserie (viktigt till eventet, ej till släppet).
2. Sponsor-/artist-/funktionärsutfärdande (`ticket_grants`) med godkännande, kopplat till avtal.
3. Admin-flöden för transfer/byte med Pretix write-token.
4. `pending_changes`-diff vid omgranskning (så att godkänd profil inte försvinner vid mindre ändring).
5. Röstning per biljett, "lastbil på plats"-karta, `arrived_at` i publik vy.
6. Automatisk retention/anonymisering, DSR-export med fil-nedladdning.
7. In-app-skanning/uppslag för support, offline-fallback.
8. Egen checkout (endast om verkligt behov uppstår; kräver omvärdering).

---

## 22. Risker och motåtgärder

| Risk | Sannolikhet/påverkan | Åtgärd |
|---|---|---|
| Webhook når inte funktionen pga JWT-krav (särskilt self-hosted) | Hög / Hög | Avsnitt 3.3; testa i staging först; polling som skyddsnät |
| Self-hosted Pretix utan bakgrundskö => inga webhook-retries, långsamma mejl/PDF | Medel / Hög | Kräv Celery/Redis; korta pollingintervall; eller välj pretix.eu |
| Pretix-API-ändringar (t.ex. frågor -> "data fields" i nyare docs) | Medel / Medel | Pinna version, kontraktstest, normaliserare tolerant för båda former |
| Rate limit 360/min (pretix.eu) tar slut vid spurt | Låg / Medel | Budget 200/min, token bucket, coalescing, `with_availability` i ett anrop |
| Släpptrafik tar ner egen DB/vyer | Medel / Hög | Läs via cachad vy/CDN, polla med jitter, publika vyer är lätta; lasttesta |
| Read model visar "tillgänglig" fast slutsålt | Hög / Låg | Ärlig copy, Pretix är sista ordet, kort refresh under släpp |
| Överförsäljning av sponsor-/artistkvot eller dubbla utfärdanden | Låg / Medel | Egna quotas, `block_quota`, idempotenta grants, cap-trigger, tvåstegsgodkännande |
| GDPR: felaktig publicering, bunden eller ogiltig samtyckesfråga, kvarglömd PII | Medel / Hög | Separat valfria samtycken, moderering, allowlist, retention, DSR-runbook, juridisk granskning av texter |
| RLS-hål (befintliga `USING (true)`) utnyttjas | Hög / Hög | M1 först; RLS-tester i CI |
| Magic link-mejl rate-limitas på släppdagen | Hög / Medel | Egen SMTP, informera att Mina sidor inte krävs för biljetten |
| Token läcker/rotation glöms | Låg / Hög | Minsta behörighet, secrets, rotationsrutin, larm på 401 |
| Shared Supabase: `_shared`-kod/namnkrockar, cron-jobb som stör andra appar | Medel / Medel | Prefix `truckmeet-`, `_truckmeet/`, cron-jobbnamn med prefix, resursbudget (jobbbatchstorlek) |
| Dubbelsystem (Prisma-tabeller + Bolt) skapar förvirring | Hög / Låg | M4-drop efter bekräftelse; AGENTS.md uppdateras |
| Pretix-widget kolliderar med CSP/COOP | Medel / Medel | CSP-lista (10.1), `same-origin-allow-popups` eller `disable-iframe`; testa i alla webbläsare |
| Offline-skanning ger check-in-burst och sen statistik | Medel / Låg | Dedupe+prioritet, status-polling som bas, `captured_at`-varning |

---

## 23. Beslut som behövs

1. **pretix.eu eller self-hosted?** Rekommendation: pretix.eu för första säsongen (drift, skalning, backup, retry-kö, betalintegration ingår; hostad sätter rate limits men ger stabilitet). Self-hosted om kostnad/datakontroll överväger och någon äger drift, uppdateringar, Celery, backup och släpplast. Koden är neutral (`base_url`, slugs, secrets).
2. Egen shop-domän (rekommenderas) och betalmetoder (Swish/kort via Pretix-plugin/Stripe **[verifiera aktuell Swish-lösning för vald Pretix-miljö]**).
3. Stagingstrategi i den delade Supabase (separat projekt eller schema).
4. Avbokning/ändringsavgift/vidareförsäljning (avsnitt 15) och namnbindning.
5. Offentlighetsgrad för förare (förnamn/åkeri) och reg.nr, samt retention (förslag 12 mån).
6. Vilka kategorier av gratisbiljetter som finns och vem som godkänner (en eller två personer).
7. Om `events.stage` ska uppdateras automatiskt av biljettfaser.

---

## 24. Prioriterad uppgiftslista för kodagenter

Konventioner: en branch per uppgift (se `AGENTS.md`), små commits, `npm run typecheck && npm run lint && npm run build` gröna, migrationer append-only, funktioner prefix `truckmeet-`. Uppgifter märkta APP gäller repot `../barorder`.

| # | Uppgift | Beroenden | Leverans / Acceptans |
|---|---|---|---|
| T01 | **RLS-härdning (M1):** `has_role`, nya policies för `pretix_orders`, `trucks`, `truck_images`, `votes`; ta bort `USING (true)` och `public_read_orders`; `update_my_truck`-RPC; `public_trucks`-vy; byt frontend-läsning av trucks till vyn. Stäng `VITE_ALLOW_ADMIN_SIGNUP`. | - | SQL-tester: anon ser bara publika vyer; vanlig inloggad ser bara egna ordrar/lastbilar; ägare kan ej ändra `status`; moderator kan. |
| T02 | **Datamodell (M2/M3):** alla tabeller i avsnitt 9, 12.2, 14.2, vyn `public_ticket_products`, kolumnutökningar, index, RLS. | T01 | Migrerar rent på tom DB; `\d`-genomgång; RLS-tester; types genererade till `src/types`. |
| T03 | **Kö-SQL:** `integration_*`-tabeller, `enqueue/claim/finish`, `take_api_tokens`, `integration_ingest_pretix_webhook`, retention, hälsovy. | T02 | pgTAP/SQL-test: dedupe, rerun, lease-återtag, backoff, dead-letter, tokenbucket. |
| T04 | **Delad kod `_truckmeet/`:** `PretixClient` (paginering via `next`, `X-Page-Generated`, Retry-After, token bucket, felklasser), `log` (skrubb), `normalizeOrder`, `truck-answers`, fixtures. | T03 | Deno-enhetstester >= 90 % på normalisering; inga nätverksanrop i tester. |
| T05 | **`truckmeet-pretix-webhook`** + `config.toml` (`verify_jwt=false`) + proxyrecept för self-hosted + webhook-simulatorskript. | T03, T04 | Dubblett ger ett jobb; fel auth 401; svarstid < 300 ms lokalt; dokumenterat nginx-exempel. |
| T06 | **`truckmeet-pretix-worker`** + handlers `sync_catalog`, `refresh_quotas`, `sync_order` (+ `pretix_apply_order` SQL), `poll_orders`, cron-jobb. | T04, T05 | Mot fixtures: ordrar/positioner/svar/quotas hamnar rätt; omkörning ändrar inget; äldre `last_modified` ignoreras; avbokad position döljer lastbil. |
| T07 | **Fordonsprofiler:** härledning i `pretix_apply_order`, samtyckesledger, `overridden_fields`, statusmaskin, trigger för återkallat samtycke. | T06 | DB-tester enligt avsnitt 18; samtycke återkallat förblir återkallat efter resync. |
| T08 | **Hemsidans shop:** `src/lib/tickets.ts`, `ShopPage` om (produktkort från vy, status, countdown med serverstid, voucher-ruta, widget-fallback), CSP-anpassning, ta bort `prettix.ts`/mock-beroende. | T02 (vyn), T06 | Fungerar med fixtures i staging; "slutsåld"/"få kvar"/"snart" visas rätt; ingen anrop till Pretix från besökarens webbläsare utom widgeten. |
| T09 | **Mina sidor:** Supabase Auth OTP, egen SMTP-guide, `AccountPage` biljettflik, `claim_my_trucks`, `truckmeet-account` (PDF, QR on demand, orderlänk, export/radering), lastbilsredigering via RPC, samtyckeshantering. | T01, T07 | Besökare ser endast egna data; PDF-nedladdning fungerar och 409/403 hanteras; ingen secret i nätverkssvar utom QR-ögonblicket. |
| T10 | **Hälsa & larm:** `truckmeet-integration-health`, `integration_health_alerts()`, mejl + push (återanvänd `notify-request`-mönstret), heartbeat. | T03, T06 | Simulerade fel (död worker, 401, stale quota) ger larm en gång (dedup) och löses upp. APP: hälsosida. |
| T11 | **Backfill/reconcile:** adminåtgärder `backfill`, `reconcile`-jobb och `sync_reconciliation_runs`. | T06 | Full resync av testevent ger 0 avvikelser; avbruten backfill återupptas. |
| T12 | **APP: biljett-/orderadmin:** orderlista (`pretix_orders` med RLS), sök, "Öppna i Pretix", "Synka om", lastbilsmoderering (kö, godkänn/avvisa/orsak, logg), `ticket_display_settings`. Flytta/ersätt `AdminOrdersPage`/`AdminTrucksPage` därifrån. | T01, T02, Supabase Auth i appen | Roller respekteras; allt skrivande går via RPC/edge function. |
| T13 | **Check-in-statistik:** `sync_checkin`, `refresh_checkin_stats`, `checkin_timeseries` RPC, Realtime, APP-dashboard. | T06, T12 | Simulerade incheckningar visas < 60 s; reverted slår igenom; testorder exkluderas. |
| T14 | **Grants/vouchers:** `truckmeet-ticket-admin` (voucher batch_create, 0-kr-order, revoke), `ticket_grants`, cap-trigger, tvåstegsgodkännande, sponsorvy. APP-UI. | T06, sponsoravtalsmodell i appen | Idempotent; överskrider inte avtalat antal; allt i `admin_actions`; inlösen syns i sponsorvyn. |
| T15 | **GDPR-paket:** retention-jobb, anonymiseringsfunktioner, DSR-runbook, texter för samtycke/integritetspolicy (för juridisk granskning), allowlist-gränssnitt. | T07, T09 | Anonymisering testad; inga personfält kvar i publika vyer. |
| T16 | **Tester & CI:** kontraktstest mot Pretix-testorganizer (läs), webhook-simulator i CI, RLS-matris, generalrepetition-checklista. | T05-T09 | CI grön; nattlig kontraktskörning med rapport. |
| T17 | **Dokumentation:** skriv om `PRETIX.md`, `DEPLOYMENT_SHARED_SUPABASE.md` (edge functions, cron, secrets), `SECURITY.md`; runbooks; uppdatera `AGENTS.md`. | alla | Dokument matchar implementationen, gamla Prisma-/Next-referenser borta. |
| T18 | **Städning (M4):** droppa Prisma-tabeller (efter OK), ta bort död kod. | T02, beslut | Inga referenser kvar; migrationen granskad separat. |

Kritisk linje till släpp: T01 -> T02 -> T03 -> T04 -> T05 -> T06 -> T07/T08/T09 (parallellt) -> T10 -> T11 -> T16 (repetition). T12-T15 följer för eventet och avtalen.

---

## Bilaga A: Källor (Pretix-dokumentation, läst 2026-12-07)

- docs.pretix.eu/dev/api/webhooks.html (format, Basic Auth i URL, 30 s timeout, 3 dygns retry, 410 stänger av, dubbletter möjliga, 30 dagars logg, "använd bara som trigger")
- docs.pretix.eu/dev/api/resources/webhooks.html (action types, wildcard)
- docs.pretix.eu/dev/api/resources/orders.html (status `n/p/e/c`, `modified_since` + `X-Page-Generated`, `include_canceled_positions`, `include`/`exclude`, `mark_paid/mark_canceled(cancellation_fee)`, `change`, `refunds`, `resend_link`, download-endpoints, `POST /orders/` varningar)
- docs.pretix.eu/dev/api/resources/quotas.html (`with_availability`, availability-endpoint)
- docs.pretix.eu/dev/api/resources/vouchers.html (fält, `batch_create`)
- docs.pretix.eu/dev/api/resources/checkinlists.html (`status`, positions, redeem)
- docs.pretix.eu/dev/api/ratelimit.html (360/min, 429 + Retry-After, endast pretix.eu)
- docs.pretix.eu/dev/api/resources/questions.html (frågetyper, deprecated-notis)
- docs.pretix.eu/en/latest/user/events/widget.html (attribut, `data-*`-förifyllnad, JS-API, CSP/COOP)

Punkter att verifiera mot installerad version samlas under rubriken **[verifiera]** ovan; en agent ska lista utfallet i T04/T16.
