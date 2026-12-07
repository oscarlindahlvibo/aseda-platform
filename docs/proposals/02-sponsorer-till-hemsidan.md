# Förslag 02 – Sponsorer från "Avtal klart" till hemsidan

Status: förslag för beslut. Författad 2026-12-07. Gäller repo `Asedatruckmeet` (hemsidan) och `barorder` (appen/administrationen) mot EN gemensam Supabase, schema `truckmeet`.

## Sammanfattning

1. En sponsor blir publik först när en människa godkänt en **version** av dess profil. "Avtal klart" i sponsorjakten skapar bara en `sponsorship` (sponsorskap per event), en leveranschecklista och ett **utkast**, aldrig något live. Ingen automatik publicerar eller avpublicerar innehåll.
2. Publicering är versionsbaserad: `draft -> in_review -> approved` (+ `rejected`). Live = senaste godkända version vars `go_live_at` har passerat. Schemaläggning, embargo och rollback blir därför deklarativt (inga cron-jobb styr synligheten). Akut avpublicering sker med en "dölj nu"-knapp (`hidden_at`).
3. Anon-rollen får INGEN läsrätt på bastabellerna. Hemsidan läser endast en publik vy/RPC (`public_sponsors_payload()`) som whitelistar fält. Avtalsvärde, kontakter, anteckningar och checklistor är fysiskt ointressanta för vyn.
4. Nivåer är data (`sponsor_packages` + `sponsor_package_placements`), inte kod. Frontenden hårdkodar ingen tier-logik: den får `surface` + `logo_size` per sponsor och renderar. Ny nivå eller ändrad placering = ändring i databasen.
5. Logotyper laddas upp till privat bucket, valideras och saneras av Edge Function `truckmeet-process-logo` (magic bytes, pixelbudget, SVG-sanering), och får WebP-varianter, ljus/mörk-metadata och alt-text. Publik bucket skrivs bara av servern, med innehållshashade filnamn (immutable cache).
6. Sponsorsida `/sponsorer/:slug`, erbjudande och rabattkod ligger i versionens innehåll och går genom samma granskning. Rabattkoder för enbart biljettinnehavare levereras via RPC, aldrig via publik vy.
7. Länkspårning: kakfri, aggregerad räkning (visningar när logotypen varit synlig, klick via `sendBeacon`) i `sponsor_stats_daily`, plus UTM på utgående länkar. Sponsorrapport i admin (CSV/utskrift först, delningslänk senare).
8. Cache: versionsräknare `site_revisions` + hash-baserad "tick" varje minut ger revalidering; nginx `proxy_cache` 60 s framför payloaden; logotyper cachas för evigt via hashade filnamn. Service workern (`public/sw.js`, cache-first) och nginx-regeln `immutable` på orubbade filnamn måste åtgärdas annars visas gamla/avpublicerade sponsorer.
9. Förhandsgranskning sker i den riktiga hemsidan via `?preview=<token>` (kortlivad token, `noindex`, ingen spårning), så admin och sajt aldrig driver isär.
10. Viktigaste fynd i nuläget: alla inloggade (även lastbilsägare som skapar konto) kan skriva sponsorer och ladda upp filer; `sponsors` är läsbar i sin helhet för anon; 62 importerade sponsorer ligger i JS-bundlen och används som tyst fallback; flera importerade rader har fel webbadress/text. Detta måste åtgärdas innan något annat (uppgift S-01).
11. MVP = säkerhetsfix, kärnschema, publik vy, publiceringsflöde, logobearbetning, sponsorlista/startsida/footer/sponsorsida, adminredigerare med publiceringspanel, migrering av legacy. Senare: sponsorportal, "Presenteras av" på trucks/program/nyheter, prerender, biljettinnehavarkoder, rapportlänk.
12. Uppgiftslistan (kapitel 18) har 26 uppgifter med beroenden och acceptanskriterier, avsedda att tas av en kodagent var.

---

## 1. Nuläge (verifierat i koden)

| Område | Fynd | Följd |
|---|---|---|
| `supabase/migrations/20260817000000_bolt_cms_sponsors_artists.sql` | `sponsors(id, name, description, logo_url, website_url, tier, display_order, is_active, ...)`. Policy `public_read_sponsors USING (true)` för anon, och `admin_insert/update/delete_sponsors TO authenticated WITH CHECK (true)`. Kommentaren säger "any authenticated user is an admin". | Inaktiva sponsorer är läsbara för alla (filtret `is_active` ligger bara i klienten). **Alla inloggade kan skriva**, inkl. lastbilsägare som skapar konto på hemsidan (`trucks.owner_id = auth.uid()`). |
| `20260928000000_import_legacy_sponsors.sql` | `GRANT SELECT ON ALL TABLES IN SCHEMA truckmeet TO anon` och 62 sponsorer: 1 main, 1 platinum, 36 gold, 18 silver, 6 bronze. Tabellen saknar `event_id` och slug. | Anon har läsrätt på alla *nuvarande* tabeller i schemat. 36 "guld" tyder på att branschutställare blandats in i guldnivån (kräver mänsklig granskning). |
| Datakvalitet i importen | Uppvidinge Kommun har `website_url = http://dekaltrim.nu` (fel). JSC Koncernen har `https://vibofast.se` som webb och beskrivningen innehåller text om Uppvidinge. `config.ts` har en tredje version av samma två sponsorer med annan URL och logotyp (hotlinkad från asedatruckmeet.se / uppvidinge.se). | Importen får inte bli "godkänd" automatiskt. |
| `20260928001000_sponsor_logo_storage.sql` | Bucket `truckmeet-media` är publik, `INSERT/UPDATE/DELETE TO authenticated` utan rollkontroll, ingen MIME- eller storleksgräns i bucketen. | Vilken inloggad användare som helst kan lagra valfri fil (inkl. SVG med script) på vår domän. |
| `AdminSponsorsPage.tsx` | Klientvalidering (PNG/JPG/WebP/SVG, 5 MB), sökväg `sponsors/<uuid>.<ext från filnamn>`, `getPublicUrl` sparas i `logo_url`. Ingen serverkontroll. "Radera" är hård radering. | Ingen sanering, inga varianter, ingen alt-text, ingen historik. |
| `useSponsors.ts` | Importerar `data/legacy-sponsors.json` (hamnar i JS-bundlen) och faller tillbaka på den vid tomt/felat svar. `HomePage` och `SponsorsPage` faller dessutom tillbaka på `config.ts`. | Avpublicerad/ändrad sponsor kan fortfarande visas. Fel data döljs i stället för att synas. |
| `SponsorLogo.tsx` | `<img alt={name}>` utan `width/height`, `onError` döljer bilden och visar syskon som kanske inte finns. Alla sidor lägger logotyper på vit ruta (`bg-white`). | CLS, ingen srcset, inget stöd för mörk bakgrund. |
| `SponsorsPage.tsx` / `HomePage.tsx` | Tier-logik (storlekar, kolumner, "första main, första platinum") hårdkodad på flera ställen. Hela huvudpartner-kortet är en `<a>`. | Placering/storlek kan inte styras av data. Tillgänglighetsnamn för hela kortet blir långt. |
| `events.stat_partners_value` | Handmatat tal (seed: 34). | Ska härledas från publik vy. |
| `public/sw.js` | Cache-first för alla same-origin GET, precache `/`. | Gammalt app-skal och gamla filer (inkl. `/imported-sponsors/*`) serveras tills cachen byts. |
| `deploy/nginx.conf` | `Cache-Control: public, max-age=31536000, immutable` på alla png/webp/svg/js/css. | Kräver innehållshashade filnamn. Dagens `/imported-sponsors/x.png` kan aldrig uppdateras. |
| `foundation`-migrationen | Innehåller Prisma-liknande citerade tabeller (`Partner`, `PartnerTier`, `Exhibitor`, `MediaAsset`, `AuditLog`, `AnalyticsEvent`) som inte används av någon kod. De lever parallellt med Bolt-tabellerna med gemener. | Två konkurrerande modeller. Förslaget bygger vidare på Bolt-spåret (snake_case) och föreslår att de döda tabellerna tas bort (S-25). |
| Roller | `admin_users.role` har CHECK på åtta roller (ingen sponsorroll). Inga RLS-policyer använder den. | Behörighet via `has_role()` införs här. |

Antaganden om det separata förslaget (sponsorjakten): det finns en pipeline med tabell `sponsor_deals` (minst `id uuid`, `company_id uuid`, `event_id uuid`, `package_code text`, `stage text`) där stadiet `'avtal_klart'` markerar vunnen affär, samt en bolagstabell `sponsor_companies(id, name, org_number, ...)`. Detta förslag kräver ENDAST gränssnittet `truckmeet.on_deal_won(deal_id uuid)` (kapitel 8). Namn kan justeras när jaktförslaget är fastlagt.

## 2. Designprinciper

1. **Publicering är en handling av en människa med en roll.** Pipeline-stadium ändrar aldrig vad besökare ser.
2. **Bastabeller är aldrig publika.** Anon når bara `v_public_*`-vyer och `public_*`-RPC. Nya kolumner är privata tills någon uttryckligen lägger dem i vyn.
3. **Frontenden är dum.** Den renderar `surface`/`size`/`variant` från databasen. Inga `if tier === 'gold'` i React.
4. **Allt som är live är en oföränderlig version.** Redigering sker i ny utkastversion; historik, diff och rollback är gratis.
5. **Filer är oföränderliga.** Ny logotyp = nytt filnamn (innehållshash). Cache behöver aldrig rensas för bilder.
6. **Fail visible.** Inga tysta fallbacks till inbakad data. Tom lista visar tom lista (eller en vänlig text) och loggar fel.
7. **Brytande ändringar är OK** (inget är i drift), men migreringen ska ändå vara spårbar och köras via append-only-migrationer enligt AGENTS.md.

## 3. Publiceringsmodell

### 3.1 Tillstånd

Två nivåer, medvetet åtskilda:

**Sponsorskapets livscykel** (`sponsorships.lifecycle`, per sponsor och event):

| Värde | Svenska i UI | Betydelse |
|---|---|---|
| `onboarding` | Väntar på material | Avtal klart, leveranser pågår. Kan ha utkast men inget publicerat. |
| `active` | Aktiv | Får synas på sajten (om en godkänd version finns). |
| `ended` | Avslutad | Avtal hävt/event slut. Syns inte. Behålls för historik/rapport. |

**Versionens status** (`sponsorship_versions.status`):

| Status | Svenska | Vem/hur |
|---|---|---|
| `draft` | Utkast | Skapas automatiskt vid "Avtal klart" (förifyllt) eller av redaktör. Redigerbart. |
| `in_review` | Granskas | `submit_for_review()`. Låst för redigering. Readiness-kontroll körs. |
| `approved` | Godkänd | `approve_version(id, go_live_at)`. Live när `go_live_at <= now()`. |
| `rejected` | Underkänd | `reject_version(id, comment)`. Kommentar tvingas fram; blir redigerbar igen (ny version klonas). |
| `withdrawn` | Återkallad | Återkallad innan den gick live (eller ersatt av rollback). |

Härledda visningsstatus i admin (inget extra lagrat): **Schemalagd** (godkänd, `go_live_at` i framtiden), **Live** (godkänd och passerad, senaste), **Dold** (`hidden_at` satt), **Avpublicerad enligt schema** (`unpublish_at` passerat).

```
 [Avtal klart] -> sponsorship(onboarding) + utkast v1 + checklista
        |
 draft --submit--> in_review --approve(go_live_at)--> approved --(tid passerar)--> LIVE
   ^                   |                                  |
   +----reject---------+                                  +--hide_now()--> Dold (hidden_at)
   +---- ny utkastversion vid ändring av live-innehåll ----+--rollback_to(v)--> ny version = klon av v
```

Regel: det finns högst ETT öppet utkast/granskningsobjekt per sponsorskap (partiellt unikt index), men live-versionen berörs inte av pågående redigering.

### 3.2 Avpublicering

- **Omedelbart ("Dölj nu")**: `hide_sponsorship(id, reason)` sätter `hidden_at = now()`, loggar, bumpar revision och triggar cache-refresh. Kräver roll, inte granskning. Detta är nödbromsen (t.ex. sponsor drar sig ur, fel logotyp, juridiskt problem).
- **Schemalagd**: `unpublish_at` på sponsorskapet (t.ex. dagen efter eventet) – vyn filtrerar på `now()`.
- **Avtal hävt**: pipeline-stadiet byter från "Avtal klart" till förlorad/hävd -> `needs_attention = 'deal_reverted'` och en uppgift till admin. **Ingen automatisk avpublicering** (en felklickad pipeline får inte släcka huvudsponsorn), men flaggan syns tydligt i adminlistan och på publiceringspanelen.
- **Event slut**: vyn visar bara sponsorskap för `events.is_active`. Gamla år hamnar i arkiv (egen vy `v_public_sponsor_archive`, senare).
- **Radering**: aldrig hård radering via UI. `lifecycle = 'ended'`. Hård radering endast av SUPER_ADMIN via RPC (GDPR/rättelse) och loggas.

### 3.3 Roller och fyra ögon

Ny roll `SPONSOR_MANAGER` i `admin_users.role`. Behörighetsmatris:

| Åtgärd | CONTENT_EDITOR | SPONSOR_MANAGER | EVENT_ADMIN / SUPER_ADMIN |
|---|---|---|---|
| Redigera utkast, ladda upp logotyp | ja | ja | ja |
| Skicka till granskning | ja | ja | ja |
| Godkänna/schemalägga | nej | ja | ja |
| Dölj nu / återpublicera | nej | ja | ja |
| Ändra paket/placeringsmatris | nej | nej | ja |
| Se avtalsvärde/kontakter | nej | ja | ja |

Inställning `require_four_eyes` (i `site_settings` eller ny `sponsor_settings`, standard **av** eftersom föreningen är liten): när på får godkännaren inte vara samma person som `created_by`/`submitted_by`, utom SUPER_ADMIN med motivering. Alla åtgärder skrivs till `audit_log` oavsett.

## 4. Datamodell

### 4.1 Publikt vs internt (fältindelning)

| Fält | Publikt | Internt | Kommentar |
|---|---|---|---|
| Visningsnamn, slug | X | | Slug oföränderlig efter första publicering (alias-tabell vid byte). |
| Kort slogan (`tagline`, ≤ 90 tecken) | X | | |
| Beskrivning (`description_md`, begränsad markdown) | X | | Teckengräns per paket. |
| Webbadress | X | | Valideras `https?://`, HEAD-kontroll i readiness. |
| Sociala länkar (instagram, facebook, linkedin, youtube) | X | | Endast whitelistade domäner. |
| Logotyp (asset-id -> varianter, alt) | X | | Originalfil är privat. |
| Bilder i galleri (max per paket) | X | | Samma assetpipeline. |
| Erbjudande: titel, text, giltighet, kod (publik) | X | | Kod för biljettinnehavare via RPC, inte vy. |
| Monter/plats (`booth`, `map_poi_id`) | X | | Länk till karta. |
| Paketnamn/nivå | X | | Namn, ej pris. |
| Offentlig kontakt (valfritt, med samtycke) | X | | Standard av. Personuppgift. |
| Bolagsnamn (juridiskt), org.nr | | X | |
| Avtalsvärde, fakturastatus, villkor, avtals-PDF | | X | Ligger i jaktens/avtalets tabeller, inte här. |
| Kontaktpersoner, telefon, e-post | | X | |
| Interna anteckningar, granskningskommentarer | | X | |
| Checklista för leveranser | | X | Resultat (t.ex. "nyhetsinlägg publicerat") kan länkas i rapporten. |
| Deal-id, pipeline-historik | | X | |
| Visnings-/klickstatistik | | X | Aggregerat visas för sponsorn via rapport (senare delningslänk). |
| Original-logotypfiler | | X | Privat bucket. |

Mekanism: allt i bastabellerna är staff-only. Det publika uttaget är en explicit projektion (kapitel 10), inte kolumnrättigheter.

### 4.2 Schema (SQL-skiss)

Fil: `supabase/migrations/20261210000000_sponsor_publishing_core.sql` (namn exempel, append-only). Skissen är avsiktligt komprimerad; agenten ska komplettera index, kommentarer och `updated_at`-triggers enligt befintligt mönster.

```sql
SET search_path TO truckmeet, public;

-- 0. Roller och hjälpfunktioner ---------------------------------------------
ALTER TABLE admin_users DROP CONSTRAINT IF EXISTS admin_users_role_check;
ALTER TABLE admin_users ADD CONSTRAINT admin_users_role_check CHECK (role IN
  ('SUPER_ADMIN','EVENT_ADMIN','CONTENT_EDITOR','TICKET_ADMIN','TRUCK_MODERATOR',
   'MAP_EDITOR','VOTE_ADMIN','STAFF_READONLY','SPONSOR_MANAGER'));

CREATE OR REPLACE FUNCTION has_role(roles text[]) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = truckmeet, public AS $$
  SELECT EXISTS (SELECT 1 FROM admin_users a
                 WHERE a.user_id = auth.uid() AND a.role = ANY (roles || ARRAY['SUPER_ADMIN']));
$$;
REVOKE ALL ON FUNCTION has_role(text[]) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION has_role(text[]) TO authenticated;

-- 1. Paket och placering (data, inte kod) ------------------------------------
CREATE TABLE sponsor_packages (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  event_id uuid NOT NULL REFERENCES events(id) ON DELETE CASCADE,
  code text NOT NULL,                    -- main|platinum|gold|silver|bronze|exhibitor|media
  name text NOT NULL,                    -- 'Guldpartner'
  name_plural text NOT NULL,             -- 'Guldpartners'
  kind text NOT NULL DEFAULT 'sponsor' CHECK (kind IN ('sponsor','exhibitor','media','in_kind')),
  rank int NOT NULL,                     -- lägre = högre upp
  max_count int,                         -- t.ex. main = 1
  list_price_sek int,                    -- INTERNT, exponeras aldrig
  has_profile_page boolean NOT NULL DEFAULT false,
  allow_offer boolean NOT NULL DEFAULT false,
  max_gallery_images int NOT NULL DEFAULT 0,
  description_max_chars int NOT NULL DEFAULT 300,
  UNIQUE (event_id, code)
);

CREATE TABLE sponsor_package_placements (
  package_id uuid NOT NULL REFERENCES sponsor_packages(id) ON DELETE CASCADE,
  surface text NOT NULL CHECK (surface IN
    ('home_hero','home_partners','sponsor_list','sponsor_page','footer','news_footer')),
  logo_size text NOT NULL CHECK (logo_size IN ('xl','l','m','s','xs')),
  show_name boolean NOT NULL DEFAULT true,
  show_description boolean NOT NULL DEFAULT false,
  show_link boolean NOT NULL DEFAULT true,
  max_items int,                         -- tak per yta och paket (null = alla)
  sort_weight int NOT NULL DEFAULT 100,
  PRIMARY KEY (package_id, surface)
);

-- 2. Sponsor (bolagsidentitet, event-oberoende) -----------------------------
ALTER TABLE sponsors RENAME TO sponsors_legacy_v1;     -- behålls tills S-25
CREATE TABLE sponsors (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid UNIQUE,                -- FK till jaktens bolagstabell (separat förslag)
  slug text NOT NULL UNIQUE CHECK (slug ~ '^[a-z0-9]+(-[a-z0-9]+)*$' AND length(slug) <= 60),
  name text NOT NULL,                    -- visningsnamn
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE sponsor_slug_history (
  slug text PRIMARY KEY, sponsor_id uuid NOT NULL REFERENCES sponsors(id) ON DELETE CASCADE,
  retired_at timestamptz NOT NULL DEFAULT now());

-- 3. Sponsorskap per event ----------------------------------------------------
CREATE TABLE sponsorships (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  sponsor_id uuid NOT NULL REFERENCES sponsors(id) ON DELETE RESTRICT,
  event_id uuid NOT NULL REFERENCES events(id) ON DELETE CASCADE,
  package_id uuid NOT NULL REFERENCES sponsor_packages(id),
  deal_id uuid UNIQUE,                   -- sponsor_deals.id (idempotens)
  lifecycle text NOT NULL DEFAULT 'onboarding' CHECK (lifecycle IN ('onboarding','active','ended')),
  display_order int NOT NULL DEFAULT 100,
  unpublish_at timestamptz,
  hidden_at timestamptz, hidden_reason text, hidden_by uuid,
  needs_attention text,                  -- 'deal_reverted' | 'legacy_import_review' | ...
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (sponsor_id, event_id)
);

CREATE TABLE sponsorship_versions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  sponsorship_id uuid NOT NULL REFERENCES sponsorships(id) ON DELETE CASCADE,
  version_no int NOT NULL,
  status text NOT NULL DEFAULT 'draft'
    CHECK (status IN ('draft','in_review','approved','rejected','withdrawn')),
  content jsonb NOT NULL DEFAULT '{}'::jsonb,   -- se 4.3
  change_note text,
  go_live_at timestamptz,                -- satt vid approve (default now())
  created_by uuid, created_at timestamptz NOT NULL DEFAULT now(),
  submitted_by uuid, submitted_at timestamptz,
  reviewed_by uuid, reviewed_at timestamptz, review_comment text,
  UNIQUE (sponsorship_id, version_no),
  CHECK (status <> 'approved' OR go_live_at IS NOT NULL)
);
CREATE UNIQUE INDEX one_open_version_per_sponsorship
  ON sponsorship_versions (sponsorship_id) WHERE status IN ('draft','in_review');

-- 4. Filer -------------------------------------------------------------------
CREATE TABLE sponsor_assets (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  sponsor_id uuid NOT NULL REFERENCES sponsors(id) ON DELETE CASCADE,
  kind text NOT NULL CHECK (kind IN ('logo','logo_dark','image')),
  original_path text NOT NULL,           -- i bucket sponsor-originals
  original_mime text, original_bytes int, sha256 text,
  status text NOT NULL DEFAULT 'uploaded'
    CHECK (status IN ('uploaded','processing','ready','rejected')),
  reject_reason text, warnings jsonb NOT NULL DEFAULT '[]',
  width int, height int, has_alpha boolean, is_vector boolean,
  alt_text text,                         -- redaktör; default = sponsorns namn
  contrast_on_light numeric(4,2), contrast_on_dark numeric(4,2),
  allow_mono boolean NOT NULL DEFAULT false,   -- sponsorn tillåter enfärgad användning
  variants jsonb NOT NULL DEFAULT '[]',  -- [{name,fmt,w,h,bytes,path}] i bucket sponsor-public
  uploaded_by uuid, created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (sponsor_id, sha256)
);

-- 5. Leveranser ----------------------------------------------------------------
CREATE TABLE deliverable_templates (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  package_id uuid NOT NULL REFERENCES sponsor_packages(id) ON DELETE CASCADE,
  code text NOT NULL, title text NOT NULL,
  side text NOT NULL CHECK (side IN ('from_sponsor','to_sponsor')),
  required_for_publish boolean NOT NULL DEFAULT false,
  auto_complete_on text,                 -- 'version_live' | 'logo_ready' | null
  due_offset_days int,                   -- relativt event.start_date (negativt = före)
  sort int NOT NULL DEFAULT 100,
  UNIQUE (package_id, code)
);
CREATE TABLE sponsorship_deliverables (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  sponsorship_id uuid NOT NULL REFERENCES sponsorships(id) ON DELETE CASCADE,
  code text NOT NULL, title text NOT NULL,
  side text NOT NULL CHECK (side IN ('from_sponsor','to_sponsor')),
  status text NOT NULL DEFAULT 'todo' CHECK (status IN ('todo','requested','received','done','na')),
  required_for_publish boolean NOT NULL DEFAULT false,
  auto_complete_on text, due_date date, owner_user_id uuid,
  asset_id uuid REFERENCES sponsor_assets(id), evidence_url text, note text,
  done_at timestamptz, done_by uuid,
  UNIQUE (sponsorship_id, code)
);

-- 6. Revision, statistik, audit ----------------------------------------------
CREATE TABLE site_revisions (scope text PRIMARY KEY, revision bigint NOT NULL DEFAULT 1,
  live_hash text, updated_at timestamptz NOT NULL DEFAULT now());
INSERT INTO site_revisions (scope) VALUES ('sponsors') ON CONFLICT DO NOTHING;

CREATE TABLE sponsor_stats_daily (
  day date NOT NULL, sponsorship_id uuid NOT NULL REFERENCES sponsorships(id) ON DELETE CASCADE,
  surface text NOT NULL, impressions int NOT NULL DEFAULT 0, clicks int NOT NULL DEFAULT 0,
  PRIMARY KEY (day, sponsorship_id, surface));

CREATE TABLE preview_tokens (
  token_hash text PRIMARY KEY, version_id uuid NOT NULL REFERENCES sponsorship_versions(id) ON DELETE CASCADE,
  created_by uuid NOT NULL, expires_at timestamptz NOT NULL, created_at timestamptz NOT NULL DEFAULT now());

CREATE TABLE audit_log (                 -- gemensam för hela admin; återanvänd om annat förslag redan skapat den
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  at timestamptz NOT NULL DEFAULT now(), actor uuid,
  action text NOT NULL, object_type text NOT NULL, object_id uuid,
  old_value jsonb, new_value jsonb, note text);

-- 7. RLS: allt staff-only, ingen anon-åtkomst alls -----------------------------
DO $$ DECLARE t text; BEGIN
  FOREACH t IN ARRAY ARRAY['sponsor_packages','sponsor_package_placements','sponsors','sponsor_slug_history',
    'sponsorships','sponsorship_versions','sponsor_assets','deliverable_templates',
    'sponsorship_deliverables','site_revisions','sponsor_stats_daily','preview_tokens','audit_log'] LOOP
    EXECUTE format('ALTER TABLE %I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('REVOKE ALL ON %I FROM anon, authenticated', t);
    EXECUTE format('GRANT SELECT, INSERT, UPDATE ON %I TO authenticated', t);
    EXECUTE format($p$CREATE POLICY staff_rw ON %I FOR ALL TO authenticated
      USING (has_role(ARRAY['EVENT_ADMIN','SPONSOR_MANAGER','CONTENT_EDITOR']))
      WITH CHECK (has_role(ARRAY['EVENT_ADMIN','SPONSOR_MANAGER','CONTENT_EDITOR']))$p$, t);
  END LOOP;
END $$;
-- Skärp: paket/placering och status-ändrande kolumner får bara EVENT_ADMIN/SPONSOR_MANAGER ändra
-- (görs via RPC i 4.4; direkta UPDATE på sponsorship_versions.status och sponsorships.hidden_at
--  stängs med kolumnrättigheter eller BEFORE UPDATE-trigger som kräver att RPC-flaggan är satt).
```

Anmärkning: migrationen `20260928000000` gav `GRANT SELECT ON ALL TABLES IN SCHEMA truckmeet TO anon`. Det gäller bara tabeller som fanns då, men S-01 ska köra `REVOKE SELECT ON ALL TABLES IN SCHEMA truckmeet FROM anon` och sedan *uttryckligen* återge SELECT på de publika vyerna och de tabeller som medvetet är publika (events, program, nyheter m.fl. hanteras av respektive förslag; sponsorytan får inte vara beroende av den globala GRANT:en).

### 4.3 Versionsinnehållets form (`content jsonb`)

Valideras i DB med en funktion `valid_sponsor_content(jsonb)` (CHECK vid `submit_for_review`, inte vid varje utkastspar) och i klienten med zod.

```jsonc
{
  "tagline": "Logistik som löser sig",                    // <= 90 tecken
  "description_md": "Vi är ...",                          // gräns per paket; **fet**, listor, länkar
  "website_url": "https://example.se",
  "social": { "instagram": "https://instagram.com/x", "facebook": null, "linkedin": null, "youtube": null },
  "logo_asset_id": "uuid",                                // sponsor_assets(kind='logo', status='ready')
  "logo_dark_asset_id": null,                             // valfri separat logotyp för mörk bakgrund
  "gallery": [{ "asset_id": "uuid", "alt": "Vår bil på plats" }],
  "booth": "Hall A, plats 14",
  "map_poi_id": null,
  "offer": {                                              // endast om paketet har allow_offer
    "title": "10 % på däck", "body_md": "Visa koden i butiken",
    "code": "TRUCK10", "code_visibility": "public",       // 'public' | 'ticket_holders' (senare)
    "valid_from": "2027-06-25", "valid_to": "2027-07-31",
    "terms": "Gäller ej i kombination med andra rabatter", "cta_url": null
  },
  "public_contact": { "name": null, "email": null, "phone": null, "consent_note": null },
  "seo": { "title": null, "description": null }
}
```

### 4.4 RPC för publiceringsflödet (alla `SECURITY DEFINER`, roll- och tillståndskontroll, audit)

```sql
CREATE FUNCTION sponsorship_readiness(p_version uuid) RETURNS jsonb ...;   -- [{code,severity:'blocker'|'warn',message}]
CREATE FUNCTION upsert_draft(p_sponsorship uuid, p_content jsonb, p_note text) RETURNS uuid ...;
CREATE FUNCTION submit_for_review(p_version uuid) RETURNS jsonb ...;       -- kör readiness, status -> in_review
CREATE FUNCTION approve_version(p_version uuid, p_go_live timestamptz DEFAULT NULL) RETURNS void ...;
   -- kräver inga 'blocker', roll, ev. four-eyes. go_live_at := coalesce(p_go_live, now()),
   -- lifecycle onboarding -> active, bump_revision('sponsors')
CREATE FUNCTION reject_version(p_version uuid, p_comment text) RETURNS uuid ...;   -- klonar till ny draft
CREATE FUNCTION hide_sponsorship(p_id uuid, p_reason text) RETURNS void ...;       -- hidden_at = now()
CREATE FUNCTION unhide_sponsorship(p_id uuid) RETURNS void ...;
CREATE FUNCTION rollback_to_version(p_sponsorship uuid, p_version_no int) RETURNS uuid ...;
   -- skapar ny draft med innehåll från äldre version; måste godkännas som vanligt (eller 'snabb': approve direkt för SPONSOR_MANAGER)
CREATE FUNCTION create_preview_link(p_version uuid, p_hours int DEFAULT 72) RETURNS text ...;  -- returnerar klartext-token en gång
```

Exempel på readiness-regler (blocker = kan inte godkännas):

| Kod | Nivå | Regel |
|---|---|---|
| `logo_missing` | blocker | `logo_asset_id` saknas eller asset ej `ready`. |
| `logo_alt_missing` | blocker | `alt_text` tom. |
| `logo_low_res` | warn/blocker | Raster < 600 px längsta sida = warn, < 300 px = blocker (ej vektor). |
| `name_missing` / `tagline_too_long` / `description_too_long` | blocker | Enligt paketets gräns. |
| `website_invalid` | blocker | Inte https/http, eller domän på spärrlista. |
| `website_unreachable` | warn | HEAD-kontroll misslyckades (görs av Edge Function vid submit, resultatet cachas på versionen). |
| `offer_invalid_dates` | blocker | `valid_to < valid_from` eller redan passerat. |
| `offer_not_allowed` | blocker | Paketet saknar `allow_offer`. |
| `consent_missing` | blocker | `public_contact` ifylld men `consent_note` tom. |
| `deliverable_blocking` | blocker | Obligatorisk leverans (`required_for_publish`) inte `received/done/na`, t.ex. "Sponsorn har godkänt publicering". |
| `package_over_capacity` | blocker | `max_count` för paketet överskrids (t.ex. två huvudpartners). |
| `legacy_import_review` | blocker | Importerad rad som inte markerats granskad. |
| `slug_changed_after_live` | warn | Slug ändrad efter publicering (alias skapas). |

## 5. Nivåer/paket och placering

Seed för event 2027 (siffror för maxantal och storlekar är förslag att bekräfta; priser hör till jakten):

| Paket (`code`) | has_profile_page | allow_offer | Galleri | Beskr.-gräns |
|---|---|---|---|---|
| Huvudpartner (`main`, max 1) | ja | ja | 6 | 600 |
| Platinapartner (`platinum`, max 2) | ja | ja | 4 | 500 |
| Guldpartner (`gold`) | ja | ja | 2 | 300 |
| Silverpartner (`silver`) | nej | nej | 0 | 160 |
| Bronspartner (`bronze`) | nej | nej | 0 | 100 |
| Branschutställare (`exhibitor`, kind=exhibitor) | nej | valfritt | 0 | 200 |
| Mediapartner (`media`) | nej | nej | 0 | 160 |

Placeringsmatris (`sponsor_package_placements`; "-" = visas ej). Storlekstoken översätts på ETT ställe i frontenden (`logoSizes.ts`, t.ex. xl=h-24, l=h-16, m=h-12, s=h-9, xs=h-7):

| Yta | main | platinum | gold | silver | bronze | exhibitor |
|---|---|---|---|---|---|---|
| `home_hero` (partnerremsa under hero) | xl, namn+beskr. | l | - | - | - | - |
| `home_partners` (startsidans partnerblock) | xl | l | m, max 12 (roterande ordning per dygn) | s, max 8 | - | - |
| `sponsor_list` (/sponsorer) | xl, beskr.+länk | l, beskr.+länk | m, namn + kort beskr. | s, namn | xs, namn | s, kategori |
| `sponsor_page` (/sponsorer/:slug) | profilsida | profilsida | profilsida | - | - | - |
| `footer` | m | m | s, max 12 | - | - | - |
| `news_footer` ("I samarbete med" under nyhet) | m | m | - | - | - | - |

Designval:
- **Tak per yta** (`max_items`) hanterar att guld i dag är 36 rader: startsidan visar 12 roterande, hela listan finns på /sponsorer. Rotationen är deterministisk per dygn (seed = datum) för rättvis exponering och stabil cache; ingen autoplay-karusell (tillgänglighet).
- **Per-sponsorskap-justering**: `sponsorships.display_order` styr sortering inom nivå. Överstyrning av enskild yta/storlek (t.ex. "silver som köpt tillägg till startsidan") sker i fas 2 via tabellen `sponsorship_placement_overrides(sponsorship_id, surface, logo_size, enabled, valid_from, valid_to)` som vyn kombinerar med paketets standard.
- **Kontextplaceringar** (fas 2): `sponsor_placements(sponsorship_id, target_type, target_ref, label, valid_from, valid_to)` där `target_type` är `truck_class | program_item | program_stage | news_article | page`, `label` t.ex. "Presenteras av". Visas som liten logotyp + text i truckprofil/klass, programpunkt/scen och nyhetsartikel. Kräver en publik vy `v_public_placements`. Nyhetsartikelns "I samarbete med" dras från denna tabell, inte från fritext.
- **Statistikfältet på startsidan** (`events.stat_partners_value`) ersätts av `count(*)` ur payloaden.
- **Nyhetsutkast vid nytt sponsorskap**: i publiceringsförslaget (kapitel 8) erbjuds "Skapa nyhetsutkast: Välkommen {namn} som {paket}", skapat som `news_articles.is_published = false`. Aldrig auto-publicerat.

## 6. Logotyphantering

### 6.1 Buckets och RLS

```sql
INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types) VALUES
 ('sponsor-originals','sponsor-originals', false, 10485760,
   ARRAY['image/svg+xml','image/png','image/jpeg','image/webp']),
 ('sponsor-public','sponsor-public', true, 1048576,
   ARRAY['image/webp','image/png','image/svg+xml'])
ON CONFLICT (id) DO UPDATE SET public = EXCLUDED.public,
  file_size_limit = EXCLUDED.file_size_limit, allowed_mime_types = EXCLUDED.allowed_mime_types;

-- Original: endast personal, endast under sponsors/<sponsor_id>/
CREATE POLICY "sponsor originals staff read"   ON storage.objects FOR SELECT TO authenticated
  USING (bucket_id='sponsor-originals' AND truckmeet.has_role(ARRAY['EVENT_ADMIN','SPONSOR_MANAGER','CONTENT_EDITOR']));
CREATE POLICY "sponsor originals staff insert" ON storage.objects FOR INSERT TO authenticated
  WITH CHECK (bucket_id='sponsor-originals'
    AND truckmeet.has_role(ARRAY['EVENT_ADMIN','SPONSOR_MANAGER','CONTENT_EDITOR'])
    AND (storage.foldername(name))[1] = 'sponsors'
    AND (storage.foldername(name))[2] ~ '^[0-9a-f-]{36}$');
-- Ingen update/delete-policy för authenticated; radering via RPC/service role.

-- sponsor-public: ingen policy för authenticated alls (bara service role skriver).
-- Publik URL fungerar utan SELECT-policy; avsaknad av policy hindrar filistning via API.
```

Och i samma migration: strama åt `truckmeet-media` (`INSERT/UPDATE/DELETE` kräver `has_role(...)`), ta bort `sponsors/`-användningen.

### 6.2 Uppladdningsflöde

1. Admin väljer fil. Klienten gör förkontroll (typ, ≤ 10 MB) enbart för UX.
2. Klienten laddar upp till `sponsor-originals/sponsors/<sponsor_id>/<asset_id>` och skapar rad i `sponsor_assets` (`status='uploaded'`).
3. Klienten anropar `truckmeet-process-logo` med `asset_id` (JWT verifieras; funktionen kontrollerar roll).
4. Funktionen (service role) laddar ned originalet och gör, i ordning:
   1. **Typ på riktigt**: magic bytes (PNG `89 50 4E 47`, JPEG `FF D8 FF`, WebP `RIFF....WEBP`, SVG = XML-text). Klientens MIME ignoreras. Avvisa allt annat (PDF/AI/EPS ger meddelandet "Exportera som SVG eller PNG").
   2. **Budget**: filstorlek ≤ 10 MB; raster ≤ 25 megapixel (skydd mot decompression bomb och minnesgräns i Edge Function); SVG ≤ 500 kB och ≤ 5 000 noder.
   3. **Dedupe** på SHA-256 (`UNIQUE(sponsor_id, sha256)`): samma fil återanvänds.
   4. **Sanering** (SVG, se 6.3). Raster omkodas alltid (EXIF/ICC/metadata rensas; ICC konverteras till sRGB), så skadad eller polyglot-fil aldrig serveras som den kom.
   5. **Analys**: dimensioner, alfa, hörnfärg (ogenomskinlig bakgrund?), luminansfördelning över synliga pixlar, kontrast mot vitt och mot sajtens mörka bakgrund (kapitel 6.4).
   6. **Trimning** av tomma/enfärgade kanter (alfa < 8 eller likfärgat med hörnet) + 4 % marginal, så logotyper får jämn visuell vikt.
   7. **Varianter** (WebP, near-lossless/lossless för platta logotyper; kvalitet 85 för foton): bredd 160, 320, 640 (och 1280 för `xl`) + `mono-white`/`mono-dark` om `allow_mono`. SVG sparas även sanerad som `vector`-variant och rastreras till WebP-fallbacks (resvg-wasm).
   8. **Filnamn**: `sponsor-public/<sponsor_id>/<asset_id>/<variant>-<w>.<sha8>.webp`, uppladdat med `contentType` satt av servern och `cacheControl: 'public, max-age=31536000, immutable'`.
   9. Uppdatera `sponsor_assets` (`status='ready'|'rejected'`, `variants`, `warnings`, mått, kontrastvärden). Fel ger `rejected` + `reject_reason` på svenska.
5. Klienten pollar/lyssnar (Realtime eller 1 s polling) och visar resultat och varningar ("Låg upplösning", "Text i SVG är inte omvandlad till kurvor", "Logotypen har ogenomskinlig vit bakgrund").

Teknikval att verifiera i S-06: ImageMagick-WASM eller jSquash i Deno-runtime (Supabase Edge har minnesgräns, därför 25 MP-taket). Reservplan om gränserna stör: en liten Node-worker med `sharp` på den delade servern som anropas av samma funktion. Supabase Image Transformation är ett alternativ men är plan-beroende och ger varken sanering eller analys, så det är inte förstahandsval.

### 6.3 SVG-sanering (obligatorisk, whitelistbaserad)

- Parsa med strikt XML-parser **utan** DTD/entiteter (avvisa `<!DOCTYPE`, `<!ENTITY>`, XInclude) för att stoppa XXE/billion laughs.
- Tillåtna element: `svg, g, defs, path, rect, circle, ellipse, line, polyline, polygon, linearGradient, radialGradient, stop, clipPath, mask, pattern, symbol, use (endast #-referens), title, desc, text, tspan`. Allt annat tas bort (särskilt `script`, `foreignObject`, `style` med `@import`/`url(` mot extern, `animate*`, `set`, `a`, `iframe`, `image` -> avvisa hela filen med "SVG med inbäddade bilder stöds inte, exportera som PNG/WebP").
- Attribut: allow-list; ta bort `on*`, `href`/`xlink:href` som inte börjar med `#`, `style` med `url(`/`expression(`/`javascript:`, alla `data:`-URI:er.
- Kräv `viewBox`; sätt `width/height` borta (skalning via CSS). Rensa kommentarer, `metadata`, editor-namnrymder (Inkscape/Illustrator). Kör `svgo` med fast konfiguration som sista steg.
- Varna om `<text>` utan inbäddat teckensnitt ("konvertera text till kurvor").
- **Visa aldrig inline.** Frontend renderar alltid SVG/rastrering via `<img>` (script körs inte i bildkontext). Servern sätter alltid `Content-Type` själv. Enhetstester med skadliga fixtures (script, `onload`, extern href, entity-bomb, `foreignObject`, CSS-`url()`).

### 6.4 Ljus/mörk bakgrund

Sajten visar idag alla logotyper på vita rutor (`bg-white`). Det är robust men tungt. Förslag:

- Lagra `contrast_on_light` och `contrast_on_dark` (WCAG-relativ luminans för medianen av synliga pixlar mot `#ffffff` respektive sajtens mörka bakgrundstoken). Logotyper är undantagna från kontrastkrav i WCAG, men vi använder 3:1 som praktisk läsbarhetsgräns.
- Val av variant i en enda funktion `pickLogo(asset, bg: 'light' | 'dark')` i frontenden:
  1. `bg='light'`: standardvarianten.
  2. `bg='dark'`: `logo_dark_asset_id` om sponsorn levererat en sådan; annars om `contrast_on_dark >= 3`: standardvarianten; annars om `allow_mono`: `mono-white`; annars **vit pillerruta** (`chip`) runt standardlogotypen (dagens beteende).
- `allow_mono` är ett medvetet val ("Sponsorn har godkänt enfärgad logotyp"), standard av, eftersom många varumärkesriktlinjer förbjuder omfärgning. Enfärgsvarianten skapas genom att alfakanalen får fyllas med vitt/svart.
- Automatisk borttagning av vit bakgrund erbjuds inte automatiskt (riskerar sönderklippta loggor); i stället varning och manuell knapp "Försök ta bort vit bakgrund" (fas 2).

### 6.5 Alt-text och tillgänglighet för bilder

- Standard `alt` = sponsorns namn (logotypen är en bild av namnet). Redaktören kan ändra (≤ 125 tecken). Tom alt är blockerande (`logo_alt_missing`).
- Renderingsregel: logotyp som ensam länk -> `alt=namn`, plus dold text "(öppnas i ny flik)". Logotyp som står bredvid synligt namn i samma länk -> `alt=""` (dekorativ) för att undvika dubbelupplästa namn.
- Galleribilder: eget alt-fält per bild (obligatoriskt, blocker).

## 7. Sponsorsidor, erbjudande och rabattkod

Rutt `/sponsorer/:slug` (endast paket med `has_profile_page`; övriga får inget eget URL och länkar direkt till sponsorns webbplats). Innehåll från versionens `content`:

- Hero: logotyp (på ljus ruta), namn, nivåmärke, slogan, knappar "Besök webbplatsen" och sociala ikoner.
- Om oss: `description_md` renderat med `react-markdown` utan rå HTML + `rehype-sanitize` (tillåt: stycken, fet/kursiv, listor, länkar). Länkar får `rel="sponsored noopener noreferrer"` och `target="_blank"`.
- Erbjudande (om satt och giltigt): rubrik, text, giltighetsdatum, kod med **Kopiera**-knapp (`aria-live="polite"` bekräftelse), villkor under en `<details>`. Utgånget erbjudande döljs i vyn på serversidan (`valid_to`).
- Hitta oss: monter/plats + länk till `/karta?poi=<id>`.
- Galleri (max antal enligt paket), lazy-loadat.
- Andra partners: raden med närliggande nivå (länkar till deras sidor).
- JSON-LD `Organization` + brödsmulor.

Rabattkoder:
- **Publik kod** (`code_visibility='public'`): del av vyn. Marknadsförs som "Erbjudande från {sponsor}". Kopieringshändelser räknas som klick (`k='o'` i spårningen).
- **Biljettinnehavarkod** (`ticket_holders`, fas 2): lagras i `sponsor_offer_codes(offer_key, code, claimed_by, claimed_at)`; koden finns **aldrig** i publik vy/payload. RPC `claim_offer_code(sponsorship_id)` kräver inloggning, verifierar att användaren har en betald order (`pretix_orders`) och rate-limitar. Visas i Mina sidor.
- Redaktionellt ansvar: sponsorn ansvarar för att erbjudandet stämmer; vi märker det tydligt som partnererbjudande (marknadsföringslagens krav på igenkännbar reklam). Kontaktpersoners uppgifter publiceras bara med dokumenterat samtycke (readiness-regel `consent_missing`). Juridisk bedömning ligger utanför detta förslag.

## 8. Dataflöde: Avtal klart -> live

```
Jakten: deal.stage = 'avtal_klart'
   |  (trigger AFTER UPDATE OF stage ON sponsor_deals; idempotent via sponsorships.deal_id UNIQUE)
   v
truckmeet.on_deal_won(deal_id)
   1. upsert sponsors   (matcha på company_id; skapa slug från namn, kollisionssäkert)
   2. insert sponsorships (paket från deal.package_code, event_id, lifecycle='onboarding')
   3. insert sponsorship_deliverables  <- deliverable_templates för paketet (förfallodatum = eventstart + offset)
   4. insert sponsorship_versions v1 status='draft', content förifyllt från bolagsdata (namn, webb) 
   5. skapa uppgift/notis till rollen SPONSOR_MANAGER ("Ny sponsor: {namn} - samla in material")
   6. audit_log
   v
Admin: Sponsor -> flik "Leveranser" (checklista)
   Från sponsorn:  logotyp (SVG/PNG), webbadress, kort text, erbjudande?, monterbehov, OK att publicera, ev. mörk logotyp
   Till sponsorn:  logotyp på sajten, ev. nyhetsinlägg, sociala medier, omnämnande på scen, banderoll, biljetter
   v   (bockas manuellt; "logotyp klar" bockas automatiskt när asset blir 'ready')
Publiceringsförslag (systemgenererat, visas på publiceringspanelen när alla required_for_publish är klara)
   - Förhandsvisning, readiness-lista (blockers/varningar), diff mot live
   - "Skapa nyhetsutkast" (valfritt), föreslagen go-live (default: nästa meddelandedatum / nu)
   v
Granskare: Godkänn (väljer go_live_at / embargo) | Underkänn (kommentar)
   v
LIVE när go_live_at passerat -> tick uppdaterar revision -> cache förnyas
   v
Leverans "Logotyp på hemsidan" bockas automatiskt (auto_complete_on='version_live') + länk i rapport
```

Skiss för triggern (justeras mot jaktens verkliga tabeller):

```sql
CREATE FUNCTION on_deal_won(p_deal uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = truckmeet, public AS $$
DECLARE d record; v_sponsor uuid; v_pkg uuid; v_spons uuid;
BEGIN
  SELECT * INTO d FROM sponsor_deals WHERE id = p_deal FOR UPDATE;
  IF d.stage <> 'avtal_klart' THEN RETURN NULL; END IF;
  SELECT id INTO v_spons FROM sponsorships WHERE deal_id = p_deal;
  IF FOUND THEN RETURN v_spons; END IF;                    -- idempotent
  INSERT INTO sponsors (company_id, name, slug)
    SELECT c.id, c.name, unique_slug(c.name) FROM sponsor_companies c WHERE c.id = d.company_id
    ON CONFLICT (company_id) DO UPDATE SET name = sponsors.name RETURNING id INTO v_sponsor;
  SELECT id INTO v_pkg FROM sponsor_packages WHERE event_id = d.event_id AND code = d.package_code;
  INSERT INTO sponsorships (sponsor_id, event_id, package_id, deal_id)
    VALUES (v_sponsor, d.event_id, v_pkg, p_deal)
    ON CONFLICT (sponsor_id, event_id) DO UPDATE SET package_id = EXCLUDED.package_id, deal_id = EXCLUDED.deal_id,
      lifecycle = CASE WHEN sponsorships.lifecycle = 'ended' THEN 'onboarding' ELSE sponsorships.lifecycle END
    RETURNING id INTO v_spons;
  -- deliverables, draft v1, notis, audit ...
  RETURN v_spons;
END $$;
```

Hävd affär: `on_deal_reverted(deal_id)` sätter bara `needs_attention='deal_reverted'`, uppgift till admin. Paketbyte (uppgradering silver -> guld) uppdaterar `package_id` och lägger till nya leveranser, och publiceringsförslaget visar att placeringen ändras.

Förnyelse nästa år (fas 2): knapp "Förnya till {nästa event}" kopierar sponsor + senaste live-innehåll som utkast för det nya eventet, med checklistan återställd.

## 9. Förhandsgranskning

Mål: se exakt det besökaren skulle se, i sitt sammanhang (startsida, lista, profilsida, footer), innan godkännande.

- Admin klickar **Förhandsgranska** -> RPC `create_preview_link(version_id, 72)` returnerar token (klartext visas en gång; endast SHA-256 lagras).
- Länk: `https://asedatruckmeet.se/sponsorer/<slug>?preview=<token>` (och samma `?preview=` fungerar på `/` och `/sponsorer`).
- Hemsidan anropar `public_sponsors_payload_preview(token)`: ger vanlig payload där den aktuella versionen **ersätter/läggs in** för det sponsorskapet (så man ser även hur startsidan och listan ändras). Token verifieras mot `preview_tokens` (utgångsdatum), kan återkallas.
- I förhandsläge: tydligt gult band "FÖRHANDSGRANSKNING – inte publicerat", `<meta name="robots" content="noindex,nofollow">`, ingen spårning, ingen cache (inga `Cache-Control`-headers från SW, `no-store` mot payloaden), nedtoning av andra sponsorer inte nödvändig.
- Adminpanelen bäddar in samma URL i en `<iframe>` med växlare Mobil/Surfplatta/Desktop. Fördelen med iframe mot delad komponentpaket är att adminappen (React 18) och hemsidan (React 19) inte behöver dela kod och aldrig driver isär.
- Förhandsgranskning visar även **readiness** och **diff** (fältvis mot live-versionen) bredvid.

## 10. Publikt API: vyer och RPC

Princip: PostgREST exponerar schemat `truckmeet`; anon har endast `SELECT` på `v_public_*` och `EXECUTE` på `public_*`/`track_*`-funktioner.

```sql
-- Live-version per sponsorskap (deklarativ schemaläggning)
CREATE VIEW v_public_sponsor_live AS
SELECT DISTINCT ON (v.sponsorship_id) v.sponsorship_id, v.content, v.version_no
FROM sponsorship_versions v
WHERE v.status = 'approved' AND v.go_live_at <= now()
ORDER BY v.sponsorship_id, v.version_no DESC;

CREATE VIEW v_public_sponsors AS
SELECT s.id AS sponsorship_id, sp.slug, sp.name, pk.code AS tier, pk.name AS tier_name, pk.name_plural,
       pk.rank, pk.kind, pk.has_profile_page, s.display_order, e.year,
       l.content->>'tagline'         AS tagline,
       l.content->>'description_md'  AS description_md,
       l.content->>'website_url'     AS website_url,
       l.content->'social'           AS social,
       l.content->>'booth'           AS booth,
       l.content->>'map_poi_id'      AS map_poi_id,
       CASE WHEN pk.allow_offer
              AND (l.content#>>'{offer,valid_to}' IS NULL OR (l.content#>>'{offer,valid_to}')::date >= current_date)
            THEN jsonb_build_object(
              'title', l.content#>'{offer,title}', 'body_md', l.content#>'{offer,body_md}',
              'code', CASE WHEN l.content#>>'{offer,code_visibility}' = 'public' THEN l.content#>'{offer,code}' END,
              'valid_from', l.content#>'{offer,valid_from}', 'valid_to', l.content#>'{offer,valid_to}',
              'terms', l.content#>'{offer,terms}') END AS offer,
       (SELECT jsonb_build_object('alt', a.alt_text, 'w', a.width, 'h', a.height, 'variants', a.variants,
                                  'allow_mono', a.allow_mono, 'contrast_on_dark', a.contrast_on_dark)
          FROM sponsor_assets a WHERE a.id = (l.content->>'logo_asset_id')::uuid AND a.status = 'ready') AS logo,
       (SELECT jsonb_build_object('alt', a.alt_text, 'w', a.width, 'h', a.height, 'variants', a.variants)
          FROM sponsor_assets a WHERE a.id = (l.content->>'logo_dark_asset_id')::uuid AND a.status = 'ready') AS logo_dark
FROM sponsorships s
JOIN sponsors sp ON sp.id = s.sponsor_id
JOIN sponsor_packages pk ON pk.id = s.package_id
JOIN events e ON e.id = s.event_id AND e.is_active
JOIN v_public_sponsor_live l ON l.sponsorship_id = s.id
WHERE s.lifecycle = 'active' AND s.hidden_at IS NULL
  AND (s.unpublish_at IS NULL OR s.unpublish_at > now());
-- Medvetet INGET av: org.nr, kontakt, avtalsvärde, interna anteckningar, original_path, pris.

CREATE VIEW v_public_sponsor_placements AS
SELECT pl.surface, v.sponsorship_id, v.slug, pl.logo_size, pl.show_name, pl.show_description, pl.show_link,
       row_number() OVER (PARTITION BY pl.surface ORDER BY v.rank, pl.sort_weight, v.display_order, v.name) AS sort
FROM v_public_sponsors v
JOIN sponsorships s ON s.id = v.sponsorship_id
JOIN sponsor_package_placements pl ON pl.package_id = s.package_id;
-- max_items tillämpas i payload-funktionen (per surface+paket).

CREATE FUNCTION public_sponsors_payload() RETURNS jsonb
LANGUAGE sql STABLE AS $$
  SELECT jsonb_build_object(
    'revision', (SELECT revision FROM site_revisions WHERE scope='sponsors'),
    'generated_at', now(),
    'sponsors', coalesce((SELECT jsonb_agg(to_jsonb(v) ORDER BY v.rank, v.display_order, v.name) FROM v_public_sponsors v), '[]'),
    'placements', coalesce((SELECT jsonb_object_agg(surface, items) FROM (
        SELECT surface, jsonb_agg(to_jsonb(p) - 'surface' ORDER BY sort) items
        FROM v_public_sponsor_placements p GROUP BY surface) x), '{}')
  );
$$;

REVOKE ALL ON ALL TABLES IN SCHEMA truckmeet FROM anon;        -- samlad städning, se S-01
GRANT SELECT ON v_public_sponsors, v_public_sponsor_placements TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public_sponsors_payload() TO anon, authenticated;
```

Viktigt för säkerheten: vyer ägs av migrationsrollen och körs därför med ägarens rättigheter (inte anonens). Därför får vyerna aldrig välja interna kolumner. Lägg ett automatiskt test (S-03) som loggar in som anon och verifierar (1) `SELECT` från varje bastabell ger `permission denied`, (2) vyernas kolumnlista matchar en whitelist i testet (ny kolumn = testet röd tills någon beslutar).

Payloaden är liten (62 sponsorer ≈ 60–90 kB rå JSON, ≈ 12–20 kB gzip) och hämtas med ETT anrop. Detalj-sidor behöver ingen separat hämtning (samma payload; slug slås upp lokalt).

## 11. Länkspårning och sponsorrapport

### 11.1 Mätmodell

| Mått | Definition | Hur |
|---|---|---|
| Visning (impression) | Sponsorns logotyp har varit ≥ 50 % synlig i ≥ 1 s på en sidvisning, per yta | `IntersectionObserver`, en gång per sidvisning och yta |
| Klick | Klick/mittenklick/tangentbords-Enter på sponsorlänk, samt kopiering av rabattkod (`k='o'`) | `click` + `auxclick`, `navigator.sendBeacon` |
| Profilvisningar | Sidvisningar av `/sponsorer/:slug` | Räknas som impression på yta `sponsor_page` |

Inga cookies, ingen localStorage, inga identifierare. Därför rapporteras inte "unika besökare" i MVP. (Fas 2: dygnsroterande saltad hash av IP+UA i en tabell som rensas efter 48 h ger ungefärliga unika. Kräver separat bedömning av IMY/ePrivacy; fatta beslut innan det byggs.)

### 11.2 Ingestion

```sql
CREATE FUNCTION track_sponsor_events(p jsonb) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = truckmeet, public AS $$
DECLARE r jsonb; n int := 0; ua text := coalesce(current_setting('request.headers', true)::jsonb->>'user-agent','');
BEGIN
  IF jsonb_typeof(p) <> 'array' OR jsonb_array_length(p) > 50 THEN RETURN; END IF;
  IF ua = '' OR ua ~* '(bot|crawler|spider|headless|lighthouse|preview)' THEN RETURN; END IF;
  FOR r IN SELECT * FROM jsonb_array_elements(p) LOOP
    CONTINUE WHEN r->>'u' NOT IN ('home_hero','home_partners','sponsor_list','sponsor_page','footer','news_footer');
    CONTINUE WHEN NOT EXISTS (SELECT 1 FROM v_public_sponsors v WHERE v.sponsorship_id = (r->>'s')::uuid);
    INSERT INTO sponsor_stats_daily AS t (day, sponsorship_id, surface, impressions, clicks)
    VALUES ((now() AT TIME ZONE 'Europe/Stockholm')::date, (r->>'s')::uuid, r->>'u',
            CASE WHEN r->>'k' = 'i' THEN 1 ELSE 0 END, CASE WHEN r->>'k' IN ('c','o') THEN 1 ELSE 0 END)
    ON CONFLICT (day, sponsorship_id, surface) DO UPDATE
      SET impressions = t.impressions + EXCLUDED.impressions, clicks = t.clicks + EXCLUDED.clicks;
  END LOOP;
END $$;
GRANT EXECUTE ON FUNCTION track_sponsor_events(jsonb) TO anon;
```

- Klienten buffrar i minnet och skickar var 10:e sekund samt vid `visibilitychange/pagehide` via `sendBeacon` mot RPC-URL:en (kräver `apikey` som query-parameter eller en liten proxy; se S-11 för val: nginx-route `/t` -> PostgREST med nyckeln inlagd serversidan är renast och ger också rate limit via `limit_req`).
- Avvikelser dokumenteras i rapporten: adblock/Do-Not-Track kan ge underräkning; bottar filtreras grovt på User-Agent; siffrorna är indikativa.
- Skydd mot uppblåsning: nginx `limit_req` per IP, ≤ 50 händelser/anrop, bara kända sponsorskap, bara tillåtna ytor.

### 11.3 Utgående länkar

- `href` är sponsorns riktiga adress med `utm_source=asedatruckmeet&utm_medium=partner&utm_campaign=truckmeet<år>&utm_content=<yta>` (sponsorn ser trafiken i sin egen analys – ofta mer värde än våra siffror). Befintliga query-parametrar bevaras. `rel="sponsored noopener noreferrer"`.
- Ingen redirect-tjänst (`/r/<id>`): sämre för tillgänglighet/förtroende (dold destination), prefetch/bots blåser upp siffror, och ingen vinst gentemot `sendBeacon`.

### 11.4 Rapport

Admin: `sponsorship -> flik Rapport` (RPC `sponsor_report(sponsorship_id, from, to)` returnerar daglig serie + summor per yta, kräver roll).

```
 Sponsorrapport – Kronqvists Åkeri – Guldpartner – Åseda Truckmeet 2027
 Period: 2027-05-01 – 2027-07-31          [Skriv ut / PDF]  [Ladda ner CSV]
 ┌────────────┬───────────┬────────┬──────┐
 │ Yta        │ Visningar │ Klick  │ CTR  │
 │ Startsida  │ 18 420    │ 212    │ 1,2% │
 │ Partnerlista│ 6 105    │ 148    │ 2,4% │
 │ Egen sida  │ 1 240     │ 96     │ 7,7% │
 │ Footer     │ 41 880    │ 57     │ 0,1% │
 └────────────┴───────────┴────────┴──────┘
 [Dagsgraf: visningar/klick]
 Leveranser: ✔ Logotyp på hemsidan (2027-03-02)  ✔ Nyhetsinlägg (länk)  ✔ Omnämnd på scen ...
 Not: Visningar = logotyp synlig ≥ 1 s. Utan cookies; adblock kan ge underräkning.
```

Fas 2: tokeniserad skrivskyddad rapportlänk till sponsorn (`/sponsorrapport/<token>`), automatiskt utskick efter event, jämförelse mot föregående år.

## 12. Cache, revalidering och CDN

Förutsättning: hemsidan är en statisk SPA bakom nginx (`deploy/nginx.conf`), data hämtas i webbläsaren från Supabase. Ingen SSR.

| Lager | Åtgärd |
|---|---|
| **Bilder** (`sponsor-public`) | Innehållshashade filnamn + `immutable`, 1 år. Ny logotyp = ny URL. Ingen rensning någonsin. |
| **Payload** | MVP: direktanrop `public_sponsors_payload()` + klientcache (minne + `sessionStorage`, 5 min, validering mot `revision`). Fas 1b: nginx `proxy_cache` på `/data/sponsors.json` -> `…/rest/v1/rpc/public_sponsors_payload` (GET, `Accept-Profile: truckmeet`, apikey sätts av nginx). `proxy_cache_valid 200 60s; proxy_cache_use_stale updating error timeout; proxy_cache_background_update on; proxy_cache_lock on;`. Tillbaka-kompatibelt: klienten provar `/data/sponsors.json`, annars Supabase direkt. |
| **Revalidering** | Tabellen `site_revisions` + funktion `sponsors_tick()` (pg_cron, varje minut): beräknar `md5` över mängden live-versioner/sponsorskap (id + version + hidden/unpublish-status). Om hash ändrats -> `revision++` och `pg_net.http_post` mot Edge Function `truckmeet-revalidate`. Det fångar schema (go_live_at/unpublish_at passerat), manuell dölj och godkännande utan att något cron-jobb behöver känna till affärsreglerna. RPC:erna som ändrar tillstånd anropar samma `bump` direkt (inget minutdröjsmål vid manuella åtgärder). |
| **Akut avpublicering** | `hide_sponsorship` -> bump + `truckmeet-revalidate` som (a) hämtar `/data/sponsors.json` med hemlig bypass-header så nginx-cachen fylls om (OSS-nginx saknar purge), (b) vid CDN: purge via API/surrogate-key `sponsors`, (c) startar ev. prerender-bygge (fas 2). Mål: borta från sajten ≤ 70 s. |
| **Service worker** | Ändra `public/sw.js`: network-first för navigering/HTML, aldrig cache `/data/*` och aldrig Supabase-anrop, cache-first endast för innehållshashade tillgångar (`/assets/*`, sponsor-bilder). Byt `CACHE_NAME` per bygge. Ta bort precache av sidor som inte finns som riktiga filer. Annars kan gamla sponsorer visas länge efter avpublicering. |
| **nginx** | `index.html` och `/data/*` `Cache-Control: no-cache`; `/assets/*` immutable (Vite hashar redan); ta bort `immutable` på orubbade filnamn (t.ex. `/imported-sponsors/*`, vilka ändå försvinner i migreringen). |
| **Realtidsvy i admin** | Admin och förhandsgranskning använder `no-store` och går alltid mot databasen. |

CDN: om Cloudflare/liknande läggs framför kan `s-maxage=60, stale-while-revalidate=300` sättas på `/data/sponsors.json` och purge göras per URL via `truckmeet-revalidate`. Fungerar utan CDN också (nginx-cache räcker för dagens trafik).

## 13. SEO och tillgänglighet

SEO:
- **Indexering av SPA**: Sponsorsidorna är sekundära för sök, men sociala delningar (OG-kort) och Googles JS-rendering kräver bra meta. Fas 1: klientside `<title>`, `meta description`, canonical, OG via en liten `useHead`-hook (samma mönster som övriga sidor; saknas idag på de flesta sidor, `index.html` har bara statisk titel). Fas 2: **prerender vid bygge** (`scripts/prerender-sponsors.mjs`: hämtar payload, genererar `dist/sponsorer/<slug>/index.html` med title/meta/JSON-LD och app-skal; React tar över vid mount) + `sitemap.xml` med sponsorsidor. Edge Function triggar ombygge (`repository_dispatch`/webhook) vid publicering och avpublicering.
- Titel: `{Namn} – Partner | Åseda Truckmeet 2027`. Description: slogan eller första 155 tecknen av beskrivningen. Egen `seo.title/description` kan överstyra.
- **JSON-LD**: `Organization` (name, url, logo, sameAs) på sponsorsidan; på startsidans `Event`-objekt `sponsor`-listan (max 10 högsta nivåer).
- **Utgående länkar** `rel="sponsored"` (rätt signal för betalt/partnerskap).
- **Avpublicerat**: sida visar "Sponsorn finns inte längre" med HTTP-status styrd av prerender (410/404 för ombyggd sajt) + `noindex` via JS i mellantiden. Slug-byte: alias i `sponsor_slug_history` ger klientsideomdirigering och, vid prerender, 301 via nginx-map.
- Bilder har `width/height`, korrekt `alt`, `loading="lazy"` under vikningen, `fetchpriority="high"` endast på hero-logotyp.

Tillgänglighet (mål WCAG 2.2 AA):
- Landmärken och rubriknivåer: en `h1` per sida, nivåer som `h2` per paket, lista (`<ul><li>`) för partners.
- Kort ska inte vara en enda jättelänk (som `<a>` runt `SponsorsPage` huvudkort). Använd rubriklänk med "stretched link" via `::after` så hela ytan är klickbar men tillgänglighetsnamnet är kort.
- Fokusindikator tydlig på mörk bakgrund, minst 3:1; mål ≥ 24×24 px (WCAG 2.2 2.5.8).
- Länkar som öppnar ny flik: dold text "(öppnas i ny flik)".
- Ingen autoplay-karusell; rotation sker bara vid sidladdning. `prefers-reduced-motion` respekteras för hovereffekter (`group-hover:scale`).
- Rabattkodsknapp: `aria-live`-bekräftelse, kod som text (inte i bild).
- Text på glaskort (`text-white/50`, `text-xs`) kontrasterar sannolikt dåligt; höj till minst 4,5:1 och minst 14 px för beskrivningar (kontrollera med axe i S-26).
- Förhandsgranskning och admin ska också vara tangentbordsnavigerbara.

## 14. Prestanda

- Ta bort `data/legacy-sponsors.json` och `config.ts`-fallbacken ur bundeln (bundle redan ~700 kB).
- Route-baserad code-splitting (`React.lazy`) för `/sponsorer`, `/sponsorer/:slug` (och all `/admin`, som ändå ska bort).
- En enda payload per sidvisning, delad via en modulnivå-cache (en `Promise` + SWR), inte en fetch per komponent (idag gör `HomePage` och `SponsorsPage` var sin hämtning och Footer kommer göra en tredje).
- Logotyper: `<picture>`/`srcset` (160/320/640), `sizes` från storlekstoken, `width/height` från metadata (ingen CLS), `decoding="async"`, `loading="lazy"` utom ovanför vikningen. Startsidan laddar högst ~12 loggor (placeringstaket).
- Sponsorlistan (62+ kort): `content-visibility: auto` + `contain-intrinsic-size` per nivåsektion.
- Spårning: batchad, `requestIdleCallback`, ingen påverkan på INP.
- Budgetar (verifieras med Lighthouse CI i S-26): payload ≤ 25 kB gzip, snittlogga ≤ 15 kB, startsidans sponsordel ≤ 250 kB bilder, CLS 0 från sponsorblock, LCP opåverkad (hero ligger över).
- Databas: index på `sponsorship_versions(sponsorship_id, status, go_live_at)`, `sponsorships(event_id, lifecycle)`. Trafiken är liten; ingen mer optimering behövs.

## 15. Komponentstruktur (React)

### 15.1 Hemsidan (`Asedatruckmeet/src`)

```
src/features/sponsors/
  api/
    schema.ts                 zod för PublicSponsorsPayload (single source of truth för typer)
    fetchPayload.ts           /data/sponsors.json -> fallback RPC; ?preview=token -> preview-RPC
    usePublicSponsors.ts      SWR + revision-koll, delar en Promise mellan komponenter
    track.ts                  buffrad beacon: impression(sponsorshipId, surface), click(...)
  lib/
    logoSizes.ts              xl|l|m|s|xs -> Tailwind-klasser + sizes-attribut
    pickLogo.ts               pickLogo(sponsor, bg) -> {src, srcset, w, h, alt, chip:boolean}
    buildSponsorUrl.ts        UTM + befintliga params
  components/
    SponsorLogo.tsx           <picture>, chip/dark-val, lazy, spårning av synlighet
    SponsorLink.tsx           <a rel="sponsored noopener noreferrer">, klick -> track, "(ny flik)"
    SponsorCard.tsx           props: sponsor, placement (size, showDescription ...)
    SponsorSurface.tsx        <SponsorSurface surface="home_partners" /> renderar rätt layout av placements
    SponsorTierSection.tsx    rubrik + grid per paket (sponsor_list)
    FeaturedPartner.tsx       stor kort-layout (main/platinum)
    SponsorOffer.tsx          erbjudande, kopiera kod, villkor
    PresentedBy.tsx           "Presenteras av"-etikett (fas 2: trucks/program/nyheter)
    PreviewBanner.tsx
  pages/
    SponsorsPage.tsx          /sponsorer
    SponsorProfilePage.tsx    /sponsorer/:slug
  seo/
    useHead.ts                title/meta/canonical/OG/robots/JSON-LD
```

Befintliga filer: `SponsorLogo.tsx` flyttas/ersätts, `useSponsors.ts` ersätts (`useArtists` flyttas till eget hook-ställe), `SponsorsPage.tsx` och sponsordelen av `HomePage.tsx` krymper till `<SponsorSurface surface=… />`, `Footer.tsx` får `<SponsorSurface surface="footer" />`. Ny route i `app.tsx`. `AdminSponsorsPage.tsx` tas bort när appen tagit över (S-25).

### 15.2 Appen (`barorder/src`, flyttad admin)

```
src/admin/sponsors/
  SponsorsBoard.tsx            lista/kanban per status (Väntar på material / Utkast / Granskas / Schemalagd / Live / Dold) med varningsflaggor
  SponsorEditor.tsx            flikar: Innehåll | Logotyp | Erbjudande | Placering | Leveranser | Historik | Rapport
  tabs/ContentTab.tsx          formulär + live-räknare för teckengränser, markdown-förhandsvisning
  tabs/LogoTab.tsx             LogoUploader, processstatus, varningar, alt-text, allow_mono, mörk logotyp
  tabs/OfferTab.tsx
  tabs/PlacementTab.tsx        visar var sponsorn hamnar (härledd), fas 2: overrides
  tabs/DeliverablesTab.tsx     checklista, ägare, förfallodatum, bevislänk
  tabs/HistoryTab.tsx          versionslista + fältdiff + rollback
  tabs/ReportTab.tsx           tabell, graf, CSV, utskrift
  PublishPanel.tsx             readiness, förhandsgranska, schemalägg, godkänn/underkänn, dölj nu
  PreviewFrame.tsx             iframe mot hemsidan med enhetsväxlare
  ReadinessList.tsx
  LogoUploader.tsx
  api.ts                       RPC-anrop, typer genererade från samma zod/DB-typer
```

Typer: generera Supabase-typer från DB (`supabase gen types`) i båda repon; dela zod-schemat för `content` via en liten npm-paketmapp eller kopiera med CI-kontroll (beslut i S-14).

## 16. Skärmar (text-wireframes)

### 16.1 Admin: sponsorlista

```
┌ Sponsorer 2027 ───────────────────────────────────────────── [+ Ny sponsor] ┐
│ Filter: [Alla paket ▾] [Alla status ▾] [Behöver åtgärd ☐]   Sök: [________]   │
├───────────────────────────────────────────────────────────────────────────────┤
│ ⚠ 3 kräver åtgärd   ⏳ 2 väntar på material   📝 4 utkast   ✔ 41 live        │
├───────────────┬─────────┬───────────────────┬──────────────┬──────────────────┤
│ Sponsor       │ Paket   │ Status            │ Leveranser   │ Åtgärd           │
│ JSC Koncernen │ Huvud   │ ● Live            │ 8/8          │ Öppna            │
│ Nya Däck AB   │ Guld    │ ◐ Väntar material │ 3/7 (förfall)│ Påminn           │
│ Mias Butik    │ Guld    │ ● Granskas        │ 7/7          │ Granska          │
│ Dekaltrim     │ Guld    │ ⚠ Legacy-import   │ –            │ Granska import   │
│ Rörman AB     │ Silver  │ ⏱ Schemalagd 1/3  │ 6/6          │ Öppna            │
└───────────────┴─────────┴───────────────────┴──────────────┴──────────────────┘
```

### 16.2 Admin: sponsorredigerare

```
┌ ← Sponsorer │ Nya Däck AB · Guldpartner · Åseda Truckmeet 2027 · Status: Utkast ┐
│ [Innehåll] [Logotyp] [Erbjudande] [Placering] [Leveranser 3/7] [Historik] [Rapport]│
├────────────────────────────────────────┬──────────────────────────────────────────┤
│ Visningsnamn  [Nya Däck AB__________]  │ PUBLICERING                              │
│ Slogan        [Däck för tunga jobb__]  │ Status: Utkast v3 (live: v2)             │
│               34/90                    │ ✖ Logotyp saknar alt-text                │
│ Beskrivning   [markdown-editor_______] │ ✖ Obligatorisk leverans: "OK att publ."  │
│               212/300                  │ ⚠ Webbplatsen svarade inte               │
│ Webbplats     [https://nyadack.se___]  │ ✔ Beskrivning, slogan, länkar OK         │
│ Instagram     [____________________]   │                                          │
│ Monter        [Hall A, plats 14____]   │ [Förhandsgranska ▸]  [Skicka till gransk.]│
│                                        │ Go-live: (•) När godkänd  ( ) [datum/tid]│
│ [Spara utkast]                         │ ─────────────────────────────────────── │
│                                        │ [Dölj nu]  (endast om live)              │
└────────────────────────────────────────┴──────────────────────────────────────────┘
```

### 16.3 Logotyp-fliken

```
┌ Logotyp ─────────────────────────────────────────────────────────────────────┐
│ ┌ släpp fil här / välj fil ┐  SVG, PNG, WebP, JPG · max 10 MB · min 600 px     │
│ └──────────────────────────┘                                                    │
│ Status: ✔ Klar (SVG, sanerad)                                                   │
│ Varningar: ⚠ Text i SVG är inte konverterad till kurvor                         │
│ Förhandsvisning:  [på ljus ▢ Aa]  [på mörk ▇ Aa -> vit ruta används]           │
│ Alt-text:  [Nya Däck AB____________]  (standard = sponsorns namn)               │
│ ☐ Sponsorn tillåter enfärgad (vit/svart) logotyp                                │
│ Egen logotyp för mörk bakgrund:  [Ladda upp]  (valfritt)                        │
│ Varianter: 160 · 320 · 640 px WebP  (3 filer, 18 kB totalt)                     │
└─────────────────────────────────────────────────────────────────────────────────┘
```

### 16.4 Publiceringspanel (granskare)

```
┌ Granska: Nya Däck AB – utkast v3 ────────────────────────────────────────────┐
│ Ändringar mot live (v2):   beskrivning ~, logotyp ~, erbjudande + (ny)        │
│ Förhandsvisning:  [Mobil] [Surfplatta] [Desktop]   [Startsida ▾ /sponsorer ▾] │
│ ┌─────────────────────── iframe (hemsidan, ?preview=…) ───────────────────┐   │
│ └─────────────────────────────────────────────────────────────────────────┘   │
│ Kontroller:  ✔ 0 blockerande · ⚠ 1 varning                                    │
│ Publicera:  (•) Nu  ( ) Schemalagt [2027-03-01 09:00]   Avpublicera: [ingen]  │
│ ☐ Skapa nyhetsutkast "Välkommen Nya Däck AB som Guldpartner"                  │
│ Kommentar: [____________________]     [Underkänn]        [Godkänn & publicera]│
└───────────────────────────────────────────────────────────────────────────────┘
```

### 16.5 Publika ytor

```
Startsida – partnerblock                          /sponsorer/:slug
  ┌ Våra partners ──────────── Alla partners ▸┐   ┌────────────────────────────────┐
  │        [ HUVUDPARTNER – stor logotyp ]    │   │ ‹ Alla partners                 │
  │   [Platina]            [Platina]          │   │ [Logga]  Nya Däck AB            │
  │ [Guld][Guld][Guld][Guld][Guld][Guld]      │   │          GULDPARTNER            │
  │ [Guld][Guld][Guld][Guld][Guld][Guld]      │   │ Däck för tunga jobb             │
  │ Silver: namn · namn · namn · +10          │   │ [Besök webbplats ↗] [IG] [FB]   │
  └───────────────────────────────────────────┘   ├─ Erbjudande ───────────────────┤
Footer                                            │ 10 % på däck · t.o.m. 31 jul    │
  Partners: [JSC][Uppvidinge][Guld x12]           │ Kod: TRUCK10 [Kopiera]          │
                                                  ├─ Hitta oss: Hall A, plats 14 ▸ ─┤
                                                  │ Om oss … text …   [bilder]      │
                                                  └────────────────────────────────┘
```

## 17. Migrering från dagens tabeller

Förutsättning: S-01 klar (RLS/grants) och eventet 2027 finns i `events`.

1. **Frys**: `ALTER TABLE sponsors RENAME TO sponsors_legacy_v1` (data bevaras som källa). Revokera all anon/authenticated-åtkomst på den.
2. **Nytt schema** (4.2) + seed av paket/placering för 2027. Mappning: `main->main`, `platinum->platinum`, `gold->gold`, `silver->silver`, `bronze->bronze`.
3. **Datamigrering** (SQL i samma migration eller skript `scripts/migrate-legacy-sponsors.mjs` som körs med service role):
   - `sponsors`: slug från namn (`unaccent` + kebab, kollisionsnummer), namn.
   - `sponsorships`: `lifecycle='onboarding'`, `display_order = legacy.display_order`, `needs_attention='legacy_import_review'`.
   - `sponsorship_versions` v1 `status='draft'` med `tagline=''`, `description_md = description`, `website_url = website_url`, `logo_asset_id` efter steg 4. **Inget** sätts som godkänt automatiskt.
4. **Logotyper**: skript som för varje `/imported-sponsors/*` (och externa URL:er) laddar upp originalet till `sponsor-originals` och kör `truckmeet-process-logo`. Rapport över avvisade/lågupplösta filer (kända källor: `.png`/`.webp` från Odoo-importen; en del är sannolikt små eller JPG-i-PNG).
5. **Datakvalitetsgranskning** i admin: lista "Legacy-import att granska" (filter `needs_attention`) med kända fel förmarkerade (Uppvidinge-URL, JSC-beskrivning, tre olika versioner i `config.ts`). Granskaren korrigerar, markerar granskad (rensar flaggan), skickar till granskning, godkänner (batch-godkänn för likartade rader).
6. **Nivåsanering**: bedöm de 36 "guld" – flytta riktiga branschutställare till paketet `exhibitor`. Beslut tas av föreningen; verktyget är bulkändring av paket (loggas).
7. **Omkoppling av hemsidan** (S-08/S-09) till nya payloaden; ta bort legacy-JSON och `config.ts`-fallbacks i samma PR så ingen tyst fallback finns kvar.
8. **Avveckla**: efter verifierad paritet (jämför lista före/efter) -> S-25 tar bort `sponsors_legacy_v1`, `AdminSponsorsPage`, `public/imported-sponsors/`, bucket-policyer för `truckmeet-media/sponsors/`, och de döda Prisma-tabellerna.
9. **Backup/rollback**: `pg_dump -n truckmeet` före steg 1 (se `BACKUP.md`). Rollback = byt tillbaka tabellnamn och checka ut tidigare frontend (frontend hamnar i en egen branch).
10. **Statistik**: `events.stat_partners_value` ersätts med payload-räkning; kolumnen markeras utfasad.

## 18. MVP vs senare

| MVP (releasekrav för att sponsorer ska kunna visas säkert) | Fas 2 | Fas 3 / idéer |
|---|---|---|
| Säkerhetsfix RLS/grants/buckets, rollen SPONSOR_MANAGER | Sponsorportal med tokenlänk för sponsorns egen inlämning (logotyp, text, OK att publicera) | Tilläggsplaceringar per sponsorskap (overrides) som säljbar produkt |
| Kärnschema, publik vy/payload, publiceringsflöde (utkast/granskning/godkänn/schemalägg/dölj) | Kontextplaceringar: "Presenteras av" på truckklass, programpunkt, nyhetsartikel | Unika besökare (hash), A/B-test av placering |
| Logobearbetning: PNG/WebP/JPG/SVG, SVG-sanering, WebP-varianter, alt, ljus/mörk-val via chip | Mono-varianter, borttagning av vit bakgrund, separat mörk logotyp | Automatisk OG-bild per sponsor |
| `on_deal_won` + leveranschecklista (mallar per paket) | Förnyelse nästa år, påminnelser (e-post/push) för förfallna leveranser | Sponsorportal med statistik i realtid |
| Startsida, /sponsorer, footer, `/sponsorer/:slug` (med erbjudande, publik kod) | Biljettinnehavarkoder (`claim_offer_code`) | CRM-synk av rapport tillbaka till jakten |
| Förhandsgranskning via `?preview=` | Prerender + sitemap + OG per sponsor | Arkivsida per år |
| Enkel spårning (visning/klick) + rapport (tabell, CSV, utskrift) | Delningslänk för rapport, PDF-generering | |
| Migrering av 62 legacy-sponsorer med granskning | nginx `proxy_cache` + `truckmeet-revalidate` (i MVP: klientcache 5 min räcker) | |
| SW-fix och cache-header-fix | Fyra ögon som standard (om föreningen vill) | |

## 19. Risker och motåtgärder

| # | Risk | Sannolikhet/effekt | Åtgärd |
|---|---|---|---|
| 1 | Nuvarande RLS gör att alla inloggade kan ändra sponsorer och ladda upp filer; admin-signup kan vara på (AGENTS risk 1) | Hög / Hög | S-01 först. Verifiera med anon- och "vanlig användare"-tester. Inget annat i planen ska deployas före S-01. |
| 2 | Felaktig eller ogranskad legacy-data publiceras | Hög / Medel | Importen blir utkast med blockerande `legacy_import_review`; ingen tyst fallback i frontend. |
| 3 | SVG-baserad XSS/XXE/DoS | Medel / Hög | Whitelist-sanering, DTD-förbud, storleks-/nodbudget, endast `<img>`, server-satt content-type, separat bucket, tester med skadliga fixtures. |
| 4 | Gammal cache visar avpublicerad sponsor eller gammal logotyp (SW cache-first, `immutable` utan hash) | Hög / Medel | S-18 (SW network-first, hashade filnamn, 60 s-cache, revalidate-funktion); mät "tid till borta". |
| 5 | Fel sponsor visas före överenskommet datum (embargo) | Medel / Hög | `go_live_at` är obligatoriskt vid godkännande och default är "nu" bara om granskaren aktivt väljer; checklistepunkt "OK att publicera"; auditlogg. |
| 6 | Hävd affär lämnar sponsor live | Medel / Medel | Flagga `deal_reverted`, uppgift, synlig varning; ingen auto-avpublicering (hellre synlig larmflagga än oavsiktlig släckning av huvudsponsor). |
| 7 | Uppblåst eller underräknad statistik försämrar förtroende | Medel / Medel | Rapporten förklarar definitionen; nginx rate limit, botfilter, endast kända sponsorskap; UTM ger sponsorn en oberoende källa. |
| 8 | Preview skiljer sig från live (två kodbaser) | Medel / Medel | Förhandsgranskning är den riktiga sajten via iframe; ingen duplicerad rendering. |
| 9 | Edge Function-gränser (minne/CPU) vid bildbearbetning | Medel / Medel | 25 MP-tak, 10 MB-tak, timeouts; reservväg via Node-worker med `sharp`; felmeddelande "rejected" i stället för fastlåst `processing` (timeout-jobb som återställer). |
| 10 | Pipeline-kopplingen blir skör när jaktens schema ändras | Medel / Medel | Smalt gränssnitt `on_deal_won(deal_id)`, kontraktstest med fixtur; ingen annan kod läser jaktens tabeller. |
| 11 | Två parallella datamodeller (Prisma-tabeller vs Bolt-tabeller) skapar förvirring | Medel / Låg | S-25 tar bort de döda tabellerna; AGENTS.md uppdateras med "snake_case-spåret gäller". |
| 12 | Adminflytten (barorder) försenas; PIN-användare saknar Supabase Auth och kan inte nå RLS-skyddade RPC | Hög / Medel | Beroende av gemensam inloggning (plan steg 2 i AGENTS.md). Under mellantiden används hemsidans nuvarande admin med rollkontroll (tunn UI-variant i hemsidans admin som del av S-14) eller SQL-konsolen för nödfall. |
| 13 | Juridik: marknadsföringslag, personuppgifter (kontaktpersoner), spårning | Låg–Medel / Medel | Samtyckesfält, märkning "Erbjudande från partner", kakfri aggregering; bedömning av förening/jurist innan unik-besökare-spårning byggs. |
| 14 | Slugändringar bryter länkar/SEO | Låg / Låg | Slug låst efter första publicering; alias-tabell. |
| 15 | Samtidig redigering av samma sponsor | Låg / Låg | Ett öppet utkast per sponsorskap + `updated_at`-kontroll (optimistisk låsning) i `upsert_draft`. |
| 16 | Rotation/rättvisa: sponsorer klagar på ordning | Medel / Låg | Dokumenterad regel (rank, `display_order`, dygnsvis rotation inom guld på startsidan); synlig i Placering-fliken. |

## 20. Prioriterad uppgiftslista (kodagent-redo)

Förklaring: [HS] = repo `Asedatruckmeet`, [APP] = repo `barorder`, [DB] = SQL-migration (ligger i `supabase/migrations/` i hemsidans repo tills beslut om gemensam migreringsplats tas), [EF] = Edge Function under `supabase/functions/truckmeet-*`. Storlek S ≤ ½ dag, M ≈ 1–2 dagar, L ≈ 3–5 dagar. Varje uppgift ska ha egen branch och gröna `typecheck`, `lint`, `build` (HS) respektive motsvarande i APP.

### Fas A – Säkerhet och grund

**S-01 [DB] Härda sponsor- och mediaytor.** Migration: `has_role()`, rollen `SPONSOR_MANAGER`, `REVOKE SELECT ON ALL TABLES IN SCHEMA truckmeet FROM anon` följt av explicit återgivning för tabeller som andra delar av sajten läser idag (events, program, nyheter, faq, trucks m.fl. – kartlägg via grep i `src/`), byt `truckmeet-media`-policyer till `has_role()`. Stäng `VITE_ALLOW_ADMIN_SIGNUP` (koordinera med AGENTS risk 1). Acceptans: skript `scripts/test-rls.sql` visar att anon inte kan läsa/skriva `sponsors_legacy_v1`, att en vanlig inloggad användare inte kan skriva sponsorer eller ladda upp till `truckmeet-media`, och att hemsidan fortfarande renderar övriga sidor. Beroenden: inga. Storlek M.

**S-02 [DB] Kärnschema för sponsorskap.** Implementera 4.2 (paket, placering, sponsors, sponsorships, versions, assets, deliverables, stats, preview_tokens, site_revisions, audit_log, RLS-loop) + seed av paket och placeringsmatris för 2027 (kapitel 5) + index. Acceptans: migrationen kör rent på tom databas och på dagens; `\dp` visar ingen anon-åtkomst på nya tabeller; seed matchar matrisen. Beroenden: S-01. Storlek M.

**S-03 [DB] Publika vyer och payload-RPC.** Implementera `v_public_sponsor_live`, `v_public_sponsors`, `v_public_sponsor_placements`, `public_sponsors_payload()`, `public_sponsors_payload_preview(token)` samt `max_items`-tak per yta. Acceptans: SQL-test med anon-roll: (1) bastabeller ger permission denied, (2) vyernas kolumner = whitelist i testet, (3) dold/utgången/ej-go-live/avslutad sponsor syns inte, (4) offer med `ticket_holders` läcker ingen kod, (5) `max_items` respekteras. Beroenden: S-02. Storlek M.

**S-04 [DB] Publiceringsflödets RPC och readiness.** Implementera `upsert_draft`, `submit_for_review`, `approve_version`, `reject_version`, `hide_sponsorship`, `unhide_sponsorship`, `rollback_to_version`, `create_preview_link`, `sponsorship_readiness` (regeltabellen i 4.4), `bump_revision`, `sponsors_tick()` (+ pg_cron-schema, med kommentar om manuell aktivering), audit-skrivning, blockering av direkta statusändringar. Acceptans: tester för varje övergång, roller (CONTENT_EDITOR kan inte godkänna), four-eyes-flagga, idempotens, att `go_live_at` i framtiden inte syns, att tick bumpar revision när hash ändras. Beroenden: S-02. Storlek L.

**S-05 [DB] `on_deal_won` + leveransmallar.** Funktion, hävd-funktion, `unique_slug()`, seed av `deliverable_templates` per paket (förslag i 8) och AFTER UPDATE-trigger på jaktens `sponsor_deals` (skriv som separat migrationsfil som kan appliceras när jaktens tabell finns; fram till dess en SQL-test med stub-tabell). Acceptans: att köra funktionen två gånger ger ett sponsorskap; checklista får rätt förfallodatum relativt eventstart; hävd affär sätter flagga men ändrar inget publikt. Beroenden: S-02, jaktförslagets schema. Storlek M.

**S-06 [EF] `truckmeet-process-logo`.** Implementera 6.2–6.4: magic bytes, budgetar, dedupe, SVG-sanering (whitelist, DTD-förbud, svgo), omkodning av raster, trimning, analys (alfa, luminans, kontrast), WebP-varianter, valfria mono-varianter, upload till `sponsor-public` med hashade namn och immutable cache, uppdatering av `sponsor_assets`, svenska felmeddelanden, timeout-skydd. Enhetstester med fixtures i `supabase/functions/truckmeet-process-logo/__fixtures__/` (giltiga PNG/SVG/JPG/WebP + skadliga SVG: script, onload, extern href, entity-bomb, foreignObject, css url(), enorm bild, polyglot, fel magic bytes). Acceptans: alla skadliga fixtures avvisas eller saneras; inga `<script>`/`on*`/externa referenser i utdata; en 1 000×300 PNG ger tre varianter < 30 kB var. Beroenden: S-02, S-07. Storlek L.

**S-07 [DB] Buckets och storage-RLS.** Implementera 6.1. Acceptans: icke-personal kan inte lista/läsa `sponsor-originals`; ingen `authenticated`-skrivning i `sponsor-public`; filtyp/-storlek begränsas av bucketen. Beroenden: S-01. Storlek S.

### Fas B – Hemsidan

**S-08 [HS] Datalager för sponsorer.** Skapa `src/features/sponsors/api/*` (zod-schema, `fetchPayload`, `usePublicSponsors` med delad Promise + sessionStorage-SWR + revision), `lib/logoSizes.ts`, `lib/pickLogo.ts`, `lib/buildSponsorUrl.ts` med enhetstester (Vitest införs om saknas, minimalt). Ta bort `data/legacy-sponsors.json`-importen och `config.ts`-sponsorfallbacks ur koden; fel ger synlig feltext + `console.error`. Acceptans: bundeln innehåller inte legacy-JSON; typecheck/lint/build gröna; tomt svar ger vänligt tomläge. Beroenden: S-03. Storlek M.

**S-09 [HS] Placeringsstyrda ytor.** `SponsorLogo` v2 (`<picture>`, srcset, mått, chip/dark-val, alt-regler, synlighetsobservatör), `SponsorLink`, `SponsorCard`, `SponsorSurface`, `FeaturedPartner`, `SponsorTierSection`; refaktorera `HomePage`, `SponsorsPage`, `Footer` att använda dem; härled `stat_partners` ur payload. Acceptans: ingen `tier === '...'`-logik kvar i `src/pages`; visuell paritet med dagens sidor (skärmbilder före/efter i PR); axe-kontroll utan nya allvarliga fel. Beroenden: S-08. Storlek L.

**S-10 [HS] Sponsorprofilsida.** Route `/sponsorer/:slug`, `SponsorProfilePage`, `SponsorOffer` (kopiera kod, giltighet, villkor), markdown-rendering utan rå HTML med `rehype-sanitize`, `useHead` (title/description/canonical/OG/robots/JSON-LD), 404-/aliasomdirigering, länk från kort när `has_profile_page`. Acceptans: sida för paket utan profil ger 404-vy; utgånget erbjudande visas inte; markdown med `<script>` renderas som text; JSON-LD validerar. Beroenden: S-08, S-09. Storlek M.

**S-11 [HS] Spårning.** `track.ts` (buffer, `IntersectionObserver` ≥ 50 % i 1 s, klick/auxclick/kopiera, `sendBeacon`, flush vid `pagehide`), anrop mot RPC `track_sponsor_events` (inkl. DB-migration för funktionen och `sponsor_report`), nginx-route `/t` med `limit_req` i `deploy/nginx.conf`. Acceptans: en sidvisning ger exakt 1 impression per synlig sponsor och yta; inga anrop i förhandsläge eller för bottar; inga cookies/localStorage skapas. Beroenden: S-03, S-09. Storlek M.

**S-12 [HS] Förhandsläge.** `?preview=<token>`-hantering i `fetchPayload`, `PreviewBanner`, `noindex`, avstängd spårning, ingen cache. Acceptans: ogiltig/utgången token ger vanlig sajt utan fel; giltig token visar utkastet i startsida, lista, profil och footer. Beroenden: S-03, S-04, S-09. Storlek S.

**S-13 [HS] Cache-säkerhet.** Ny `public/sw.js` (network-first HTML, aldrig `/data/*` eller Supabase, versionerad cache), `deploy/nginx.conf` (no-cache för html och `/data/*`, immutable endast för hashade `/assets/*`, `proxy_cache` för `/data/sponsors.json`, `limit_req` för `/t`). Acceptans: efter deploy av ny version laddar en återkommande besökare det nya skalet vid första omladdning; ändrad payload syns ≤ 70 s. Beroenden: S-08. Storlek M.

### Fas C – Adminapp

**S-14 [APP] Sponsorlista och redigerare.** `SponsorsBoard`, `SponsorEditor` med flikarna Innehåll, Logotyp (`LogoUploader`, processstatus via polling/Realtime), Erbjudande; `api.ts` mot RPC; zod-schema för `content` delat/kopierat med CI-kontroll mot hemsidans schema. Acceptans: skapa sponsor manuellt, ladda upp SVG/PNG, se varningar, spara utkast, räknare för teckengränser; roller respekteras (CONTENT_EDITOR ser inga avtalsfält). Beroenden: S-04, S-06, S-07 och appens Supabase Auth (annars tillfällig variant i hemsidans admin enligt risk 12). Storlek L.

**S-15 [APP] Publiceringspanel och historik.** `PublishPanel`, `ReadinessList`, `PreviewFrame` (iframe + enhetsväxlare), `HistoryTab` med fältdiff och rollback, schemalägg/avpublicera/Dölj nu med bekräftelsedialog, granskningskommentarer. Acceptans: hela kedjan utkast -> granskning -> godkänn (schemalagd) -> live fungerar; Dölj nu tar bort sponsorn från publik payload ≤ 70 s; varje åtgärd syns i auditlogg. Beroenden: S-04, S-12, S-14. Storlek L.

**S-16 [APP] Leveranser och dealpanel.** `DeliverablesTab` (status, ägare, förfallodatum, bevislänk, auto-bockning), dashboard-widget "Sponsorer som väntar på material/granskning/har förfallna leveranser", notiser vid ny sponsor ("Avtal klart"), länk tillbaka till dealen. Acceptans: ny deal på `avtal_klart` ger sponsorskap, checklista och notis inom en minut; "Logotyp klar" bockas automatiskt. Beroenden: S-05, S-14. Storlek M.

**S-17 [APP] Rapportvy.** `ReportTab` (tabell per yta, dagsgraf, CSV, utskriftsstil), förklaringstext om mätdefinitioner, leveranslista i rapporten. Acceptans: CSV stämmer mot `sponsor_stats_daily`; utskrift fungerar på A4. Beroenden: S-11, S-14. Storlek M.

### Fas D – Migrering och städning

**S-18 [DB]+[script] Legacy-migrering.** Migration/skript enligt kapitel 17 steg 1–5 (`scripts/migrate-legacy-sponsors.mjs`, `scripts/migrate-legacy-logos.mjs`), rapport `docs/` -> inte committad utan utskriven: lista över avvisade/lågupplösta loggor och föreslagna datafel. Acceptans: 62 sponsorskap som `draft` + `legacy_import_review`; inga publika rader förrän godkända; skriptet är idempotent. Beroenden: S-02, S-06, S-07. Storlek M.

**S-19 [APP]/[HS] Granskningsvy för import.** Filter `needs_attention`, bulkåtgärder (byt paket, markera granskad, batch-godkänn) i `SponsorsBoard`. Acceptans: administratör kan gå från 62 flaggade till live på ≤ 1 timme utan SQL. Beroenden: S-14, S-15, S-18. Storlek M.

**S-20 [HS]/[DB] Revalidering.** Edge Function `truckmeet-revalidate` (bypass-hämtning av nginx-cache, valfri CDN-purge, valfri webhook för prerender), pg_net-anrop från `sponsors_tick()` och RPC:erna, hemlighet via Edge-secrets. Acceptans: ändring ger ny revision och förnyad cache ≤ 70 s; fel i funktionen blockerar inte publiceringen (loggas). Beroenden: S-04, S-13. Storlek M.

### Fas E – Senare

**S-21 [DB]+[HS] Kontextplaceringar** ("Presenteras av" på trucks, program, nyheter): tabell `sponsor_placements`, vy `v_public_placements`, komponent `PresentedBy`, redigering i `PlacementTab`. Beroenden: S-09, S-14. Storlek L.

**S-22 [HS] Prerender + sitemap + OG** för `/sponsorer/*` (`scripts/prerender-sponsors.mjs`, bygge triggas av `truckmeet-revalidate`). Beroenden: S-10, S-20. Storlek M.

**S-23 [EF]+[HS]+[DB] Sponsorportal** (tokenlänk, `truckmeet-sponsor-intake`, karantän-bucket, status till redaktör). Beroenden: S-06, S-14. Storlek L.

**S-24 [DB]+[HS] Biljettinnehavarkoder** (`sponsor_offer_codes`, `claim_offer_code`, Mina sidor-vy). Beroenden: S-10 och ordermodell. Storlek M.

**S-25 [HS]/[DB] Avveckling.** Ta bort `AdminSponsorsPage`, `sponsors_legacy_v1`, `public/imported-sponsors/`, `scripts/import-legacy-sponsors.mjs`, `data/legacy-sponsors.json`, sponsorrelaterade policyer på `truckmeet-media`, de döda Prisma-tabellerna (`Partner`, `PartnerTier`, `Exhibitor`, `MediaAsset`, `AuditLog`, `AnalyticsEvent` efter att ha kontrollerat att ingen annan kod använder dem), uppdatera `AGENTS.md`/`APP_API.md`. Beroenden: S-19 verifierad paritet. Storlek M.

**S-26 [HS]/[APP] Kvalitetsspärrar.** Playwright-e2e (publik lista, profil, preview, dölj), axe-kontroller, Lighthouse CI med budgetarna i kapitel 14, RLS-regressionstest i CI. Löpande, men första versionen efter S-10. Storlek M.

### Rekommenderad ordning och parallellisering

```
S-01 ─┬─ S-02 ─┬─ S-03 ─ S-08 ─ S-09 ─ S-10 ─ S-12
      │        ├─ S-04 ──────────────────────────┐
      │        ├─ S-05                            ├─ S-15
      └─ S-07 ─┴─ S-06 ───────────── S-14 ────────┘
                         S-11 (efter S-09) ─ S-17
                         S-13 (efter S-08) ─ S-20
                         S-18 ─ S-19 ─ S-25
```

MVP-grind: S-01 till S-10, S-12 till S-16, S-18, S-19 och S-13 (cache-säkerhet). S-11/S-17 (spårning/rapport) hör till MVP om rapporten ska kunna lova sponsorer siffror redan första säsongen; annars direkt efter. S-20 till S-26 senare.

## 21. Öppna frågor till beslutsfattare

1. Ska fyra ögon vara standard (kräver minst två personer med rätt roll)? Förslag: av i MVP, på inför eventveckan.
2. Vilka paket och max-antal gäller 2027, och vad ska "guld"-raderna i legacy-importen egentligen vara (sponsor eller utställare)?
3. Ska en sponsors mörka logotyp vara ett krav för huvud/platina, eller räcker vit ruta?
4. Hur långt före offentliggörande gäller embargo normalt (styr default för `go_live_at`)?
5. Vill föreningen ha unika besökare i rapporten (kräver bedömning av personuppgifts-/ePrivacy-läget) eller räcker visningar/klick?
6. Var ska migreringar bo när hemsida och app delar Supabase (hemsidans repo, appens repo eller ett eget)? Förslaget antar hemsidans `supabase/migrations/` tills beslut tas.
7. Exakta tabell- och kolumnnamn i sponsorjakten (`sponsor_deals`, `sponsor_companies`, stadiet `avtal_klart`) – bekräfta mot jaktförslaget innan S-05.
