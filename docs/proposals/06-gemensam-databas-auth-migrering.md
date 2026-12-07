# Förslag 06: Gemensam databas, auth och migrering

Författare: databas- och säkerhetsarkitekt (utkast för beslut)
Status: förslag, ingen kod är körd mot någon databas. Bilaga: `docs/proposals/06-bilaga-grundschema.sql` (första migrationen, syntaxgranskad för hand men **inte** körd, se avsnitt 11.5).

---

## 0. Sammanfattning (max 15 rader)

1. **En Supabase (self-hosted), flera Postgres-scheman**: `core`, `event`, `cms`, `staff`, `bar`, `sponsor`, `ticketing`, `truck`, `audit` (+ `pub` för anon och `private` för hemligheter). Ett schema per domän ger tydligt ägarskap och enkla grants; FK:er över scheman fungerar fritt.
2. **PostgREST exponerar allt utom `private`, men `anon` får bara USAGE på `pub`** (skrivskyddade vyer med publicerat innehåll). Alla övriga tabeller har RLS och inga anon-grants.
3. **Auth = Supabase Auth.** Ingen öppen signup (`GOTRUE_DISABLE_SIGNUP=true`), admin = e-post + lösenord + TOTP (aal2 krävs i RLS), första admin skapas av operatören via skript, aldrig från webbläsaren. `VITE_ALLOW_ADMIN_SIGNUP` och `claim_first_admin()` tas bort.
4. **Funktionärer utan e-post** får "skuggkonton" i Supabase Auth och loggar in via edge function `auth-pin-login` (funktionärskod + 6-siffrig PIN, bcrypt + pepper, låsning efter 5 fel, rate limit per IP/enhet, endast från registrerad enhet). **Delade displayer** är egna enhetskonton (`core.devices`) med engångskod vid registrering och kortlivade JWT, endast läsrätt.
5. **Behörighet = permissions + roller + tilldelningar per event** (`core.role_assignments`), kontrolleras med `core.has_permission(perm, event_id)` i RLS. Roller med `requires_mfa` kräver `aal2`. Ingen behörighet ligger i klienten eller i `user_metadata`.
6. **Gemensamma kärnentiteter**: `events`, `profiles`, `persons`, `organizations`, `locations`, `files`. Alla moduler pekar hit i stället för att äga egna kopior (barorders `users`/`locations` och hemsidans `events`/`sponsors` försvinner som egna begrepp).
7. **Audit** via generisk triggerfunktion (`audit.attach(tabell)`), append-only. **Publicering** via `status` (draft/published/archived) + `guard_publish`-trigger som kräver `*.publish`-behörighet + revisionssnapshots.
8. **Migrering**: omstart från noll med ny baslinje. Master data (sponsorer, personer, platser, produkter, schema) importeras via skript; lösenord/PIN migreras **inte** (osaltad SHA-256 kan inte räddas), nya PIN genereras.
9. **Repo**: rekommendation är ett separat backend-repo (`aseda-platform` med `supabase/`) som äger alla migrationer; frontends får genererade typer. Monorepo är ett rimligt alternativ om friktionen blir hög (avsnitt 11.1).
10. **Största riskerna**: felkonfigurerad RLS (mitigeras med pgTAP + CI-kontroll), PIN på delade enheter, backup som aldrig återställningstestats, och att barorders ~19 migrationer innehåller seed-PIN (`0000`, `2468` ...) och `anon`-policyer med `USING (true)` på *alla* tabeller inklusive `users`.
11. **MVP** = fas 0–3 i avsnitt 14 (grund, auth, hemsidans publika läsyta, appens admin för sponsorer). Bar/kök/personalliggare flyttas över i fas 4–5.

---

## 1. Utgångsläge (faktafynd i koden)

Det här är verifierat genom att läsa migrationerna och klienten, inte antaget.

**Hemsidan (`Asedatruckmeet`, schema `truckmeet`)**
- Två parallella datamodeller i samma schema: `20260815000000_truckmeet_foundation.sql` skapar Prisma-stil (`"Event"`, `"User"`, `"Partner"`, `"TruckProfile"`, `"PretixOrderReadModel"` ... 30+ tabeller med citerade CamelCase-namn, enums `Role`, `EventStage` m.fl.), medan `20260817…bolt_cms_*` skapar en snake_case-modell (`events`, `sponsors`, `artists`, `trucks`, `votes`, `map_pois` ...). Prisma-koden är borttagen enligt `AGENTS.md`, så foundation-tabellerna är sannolikt döda (verifiera med `grep` på `.from('` i `src/`, se uppgift 14.12).
- Bolt-policyerna är `FOR ALL TO authenticated USING (true) WITH CHECK (true)` på i princip alla admin-tabeller: **varje inloggad användare är admin** i databasen. `isAdmin` i `src/lib/auth.tsx` är bara UI. Dessutom sätts `isAdmin = openAdminSignup || …`, och `.env.production` har `VITE_ALLOW_ADMIN_SIGNUP=true`, så UI:t visar adminvyer för alla, och signup är öppen.
- `votes`: `INSERT … WITH CHECK (true)` för `anon` (valfritt antal röster, `voter_hash` kontrolleras inte av DB). `pretix_orders`: policy `TO anon, authenticated USING (email = jwt.email)` (anon har ingen e-post i JWT, så harmlös men förvirrande).
- Storage-bucket `truckmeet-media` är publik och **alla** `authenticated` får skriva/ändra/radera.
- `claim_first_admin()` är i sig vettig (advisory lock, `SECURITY DEFINER`, tom `admin_users` krävs) men exponerad för alla `authenticated`, och i kombination med öppen signup kan vem som helst bli första admin så länge tabellen är tom.

**Appen (`barorder`, egen self-hosted Supabase `atm-personal-supabase`, schema `public`)**
- 19 migrationer, 15 tabeller. **Alla** tabeller har `FOR … TO anon USING (true)` för select/insert/update/delete. Det betyder att anon-nyckeln (som ligger i klienten) ger full läs- och skrivrätt, inklusive `users.pin` och `users.password_hash`.
- Inloggning i klienten: `src/lib/auth.ts` jämför `SHA-256(lösenord)` (osaltad) eller klartext-`pin` mot värden som klienten själv hämtat. Seed-PIN ligger i migrationerna (`0000` admin, `2468` kök, `1357` köksskärm, `8642` schemaskärm, `9753` utställning, `1122` personalliggare, `5555` personal). Dessa ska betraktas som röjda.
- Roller är en textarray (`users.roles`), `admin` expanderas i klienten till alla roller (`getUserRoles`). Delade konton (Köksskärm, Schemaskärm ...) är i praktiken enhetsinloggning med PIN.
- Realtime via `supabase_realtime` på `kitchen_orders`, `admin_chat_messages` m.fl. Push via `push_subscriptions` (Web Push, VAPID) och `native_push_tokens`; edge function `notify-request` skickar (FCM/APNs/webpush).
- Tider lagras som `text` (`schedule_entries.day`, `start_time`, `end_time`), personallänkar som `text[]` med id:n (`assigned_staff_ids`) utan FK.

Slutsats: det finns ingen återanvändbar auktorisering i någon av de två databaserna. Omstart med ny baslinje är rätt beslut; det som ska räddas är **data** och **domänkunskap** (roller, flöden, statusvärden).

---

## 2. Schemaindelning och PostgREST-exponering

### 2.1 Ett schema eller flera?

| | Ett schema (`public`) | Flera domänscheman (rekommenderas) |
|---|---|---|
| Namnkollisioner | Måste prefixa allt (`bar_requests`, `staff_shifts`) | Naturliga namn (`bar.requests`, `staff.shifts`) |
| Behörighet | Grants per tabell, lätt att glömma | `GRANT USAGE ON SCHEMA` är en extra spärr; anon får bara `pub` |
| Överblick/ägarskap | Platt lista om 80+ tabeller | Kodagent kan ges ett schema i taget |
| PostgREST | Enklare (default) | Kräver `PGRST_DB_SCHEMAS`, klient anger schema |
| Typgenerering | Ett schema | `supabase gen types --schema a,b,c` fungerar |
| Realtime/Storage | Fungerar | Fungerar (Realtime anger `schema`), policyer refererar `core.has_permission` |
| Risk | `public` exponeras alltid; en glömd tabell är öppen | Glömd tabell i exponerat schema är *inte* öppen om authenticated saknar grant |

Beslut: **flera scheman.** Ingenting läggs i `public` (förutom Supabase-extensions).

### 2.2 Schemakarta

| Schema | Innehåll | Exponeras till |
|---|---|---|
| `core` | `events`, `profiles`, `persons`, `organizations`, `locations`, `files`, `roles`, `permissions`, `role_permissions`, `role_assignments`, `devices`, `push_endpoints`, `notifications`, `settings`; funktionerna `has_permission`, `current_event_id` | authenticated |
| `event` | `program_items`, `artists`, `maps`, `map_pois`, `map_routes`, `qr_signs`, `planning_boards/tasks`, `shopping_items`, `exhibitor_slots` | authenticated |
| `cms` | `pages`, `news_articles`, `faq_*`, `gallery_*`, `history_items`, `aftermovies`, `visit_info_sections`, `site_settings`, `event_content` | authenticated |
| `staff` | `positions`, `shifts`, `shift_assignments`, `availability`, `ledger_entries`, `messages` | authenticated |
| `bar` | `products`, `requests`, `request_items`, `kitchen_orders`, senare `stock_*` | authenticated |
| `sponsor` | `tiers`, `sponsorships`, `agreements`, `deliverables` | authenticated |
| `ticketing` | `settings`, `orders`, `order_positions`, `order_links`, `webhook_events`, `integration_errors` (Pretix = source of truth) | authenticated |
| `truck` | `profiles`, `profile_media`, `polls`, `votes` | authenticated |
| `audit` | `log`, `revisions` | authenticated (RLS: `audit.read`) |
| `pub` | **vyer**: `events`, `news`, `sponsors`, `artists`, `program`, `faq`, `gallery`, `trucks`, `map`, `site_settings` ... | **anon + authenticated** |
| `private` | PIN-hashar, rate limit, bootstrap-funktioner | ingen (ej i `PGRST_DB_SCHEMAS`) |

Extra skäl att lägga `truck` som eget schema (ej i förslagets exempellista): trucklistan är den enda delen där *externa* användare (besökare) skriver data, vilket kräver andra policymönster än personalens tabeller.

### 2.3 PostgREST-konfiguration

I self-hosted `.env` / `docker-compose.yml`:

```env
PGRST_DB_SCHEMAS=pub,core,event,cms,staff,bar,sponsor,ticketing,truck,audit
PGRST_DB_EXTRA_SEARCH_PATH=extensions
PGRST_DB_ANON_ROLE=anon
```

Regler:
- `private` finns **aldrig** i listan. Edge functions når `private` via direkt SQL-anslutning med en begränsad DB-roll (`edge_auth`, se 3.6), inte via REST.
- Klientens standard-schema är `pub` (för hemsidan) respektive `core` (för appen). Övriga nås med `supabase.schema('bar').from('requests')`; PostgREST skickar då `Accept-Profile`/`Content-Profile`.
- Efter varje migration som skapar/ändrar objekt: `NOTIFY pgrst, 'reload schema';` (läggs sist i varje migrationsfil som ändrar API-ytan).
- `anon` har `USAGE` endast på `pub`. En anon-förfrågan mot `core.persons` får därmed `42501 permission denied for schema core` redan innan RLS prövas (två skyddslager).
- Vyer i `pub` ägs av migrationsrollen och kringgår medvetet RLS på basetabellerna: de är det enda anon-ytan och innehåller **hårdkodat urval** (publicerade rader, utvalda kolumner). Skriv aldrig `select *` i en `pub`-vy. Supabase-lintern varnar för sådana vyer (security definer-semantik); varningen är avsiktlig och ska dokumenteras i CI-allowlist.
- CI-kontroll (se 11.6): inget bord i ett exponerat schema får sakna `ENABLE ROW LEVEL SECURITY`, och `anon` får inte ha grants utanför `pub`.

### 2.4 Namn- och kolumnkonventioner
- Tabeller: engelska snake_case, plural. UI-texter svenska.
- PK `id uuid default gen_random_uuid()`. Tidsstämplar `timestamptz` (aldrig `text` som barorders `start_time`).
- `event_id uuid not null references core.events` på allt som är per-event; `default core.current_event_id()` på transaktionstabeller så att klienten inte behöver skicka det.
- `created_at`, `updated_at` (trigger `core.set_updated_at`), `created_by` vid behov.
- Publicerbart: `status core.publish_status`, `published_at`, ev. `publish_at`.
- Aldrig `ON DELETE CASCADE` från `persons`/`organizations` till historik (personalliggare, sponsoravtal): använd `restrict`/`set null`.

---

## 3. Auth

### 3.1 Principer
1. **Autentisering (vem) sköts av Supabase Auth, auktorisering (vad) av `core.has_permission()` i RLS/edge functions.** `auth.users.raw_user_meta_data` är användarskrivbart och får aldrig läsas för behörighet; `raw_app_meta_data` (endast service_role) används för `kind`.
2. **Inget konto med standardbehörighet.** Ett nyskapat konto har inga roller och därmed ingen åtkomst. Det är det som gör att även en misstag-öppen signup inte ger admin (nuvarande hål).
3. **Admin-nivå kräver MFA** (`aal2` i JWT) och e-post. PIN-sessioner kan aldrig ge roller med `requires_mfa` (trigger `guard_role_assignment` + `kind`).
4. **Delade enheter har egna identiteter**, inte delade personkonton.
5. **Allt som en klient kan göra ska vara okej även om anon-nyckeln är publik** (den är det).

### 3.2 Kontotyper (`core.profiles.kind`)

| kind | Vem | Inloggning | Max-roller |
|---|---|---|---|
| `admin` | Oscar + ev. 2–5 organisatörer | e-post + lösenord + TOTP (eller magic link + TOTP) | alla, inkl. `requires_mfa` |
| `staff` | Funktionärer med e-post | magic link/OTP-kod till e-post | roller utan MFA-krav |
| `staff` (utan e-post) | Funktionärer utan e-post | funktionärskod + PIN via edge function, från registrerad enhet | roller utan MFA-krav |
| `device` | Köksdisplay, bardisplay, schemaskärm, utställnings-TV, delad surfplatta | enhetshemlighet → kortlivad session | endast `display_*` (läsrätt) |
| `visitor` | Truckägare/besökare (fas 2) | magic link/OTP till e-post, captcha | inga roller; äger bara egna rader |

### 3.3 GoTrue-konfiguration (self-hosted `.env` till auth-containern)

Namnen nedan följer Supabase self-hosting-dokumentationen; **verifiera exakta variabelnamn mot den GoTrue-version som körs** innan de läggs i produktion.

```env
GOTRUE_SITE_URL=https://personal.asedatruckmeet.se
GOTRUE_URI_ALLOW_LIST=https://personal.asedatruckmeet.se/**,https://asedatruckmeet.se/**,capacitor://localhost,http://localhost:5173/**
GOTRUE_DISABLE_SIGNUP=true                 # ingen öppen signup. Konton skapas av operatör/edge function
GOTRUE_MAILER_AUTOCONFIRM=false
GOTRUE_EXTERNAL_EMAIL_ENABLED=true
GOTRUE_PASSWORD_MIN_LENGTH=12
GOTRUE_JWT_EXP=3600                        # 1 h access token
GOTRUE_SECURITY_REFRESH_TOKEN_ROTATION_ENABLED=true
GOTRUE_SECURITY_REFRESH_TOKEN_REUSE_INTERVAL=10
GOTRUE_SESSIONS_TIMEBOX=43200              # 12 h absolut sessionstid (verifiera stöd i versionen)
GOTRUE_SESSIONS_INACTIVITY_TIMEOUT=28800   # 8 h inaktivitet
GOTRUE_MFA_TOTP_ENROLL_ENABLED=true
GOTRUE_MFA_TOTP_VERIFY_ENABLED=true
GOTRUE_MFA_MAX_ENROLLED_FACTORS=3
GOTRUE_RATE_LIMIT_EMAIL_SENT=10            # per timme, global
GOTRUE_SMTP_*                              # riktig SMTP (egen domän, SPF/DKIM/DMARC)
GOTRUE_HOOK_CUSTOM_ACCESS_TOKEN_ENABLED=false   # valfritt i MVP, se 3.9
```

Egen proxy framför (Caddy/Nginx): rate limit på `/auth/v1/token`, `/auth/v1/otp`, `/auth/v1/verify` (t.ex. 10 req/min/IP) och på `/functions/v1/auth-*`. Kong/Studio/Postgres exponeras **inte** publikt (Studio endast via VPN/SSH-tunnel).

### 3.4 Admin: e-post, lösenord, MFA, ingen signup
- Admin skapas **av operatören**, inte av klienten: `scripts/create-admin.mjs` anropar `auth.admin.createUser({ email, email_confirm: true, app_metadata: { kind: 'admin' } })` med `SERVICE_ROLE_KEY` från miljön (aldrig i repo), och skickar sedan en `recovery`/invite-länk så att admin själv väljer lösenord.
- Vid första inloggning tvingar appen **TOTP-enrollment** (`supabase.auth.mfa.enroll`) och kräver `aal2` (`mfa.challenge` + `verify`) innan adminvyer visas. Utan aal2 returnerar RLS tomt för alla `requires_mfa`-roller (se `has_permission`).
- Magic link tillåts även för admin (bekvämt), men ger bara `aal1`; steg-upp med TOTP krävs.
- Lösenordsåterställning går via e-post; MFA-faktorn måste fortfarande bevisas. Förlorad TOTP: operatören avregistrerar faktorn (`auth.admin.mfa.deleteFactor`) efter manuell identitetskontroll. Spara 2 admins så att ingen är enda nyckelhållare.
- Frontend: ta bort `VITE_ALLOW_ADMIN_SIGNUP`, `signUpFirstAdmin`, `claimFirstAdmin` och `openAdminSignup ||`. `isAdmin` ersätts med `permissions`-hämtning (`core.my_permissions()` RPC, se 4.5), enbart för UI.

### 3.5 Bootstrap av första admin
1. Operatören kör migrationerna (inkl. seed av roller).
2. `node scripts/create-admin.mjs --email oscar@…` (service_role) skapar användaren och skickar invite.
3. `select private.bootstrap_first_admin('<user uuid>')` (kan bara köras av `service_role`/psql) tilldelar `super_admin` **endast om ingen aktiv super_admin finns** (advisory lock mot race). Funktionen finns i bilagan.
4. Admin sätter lösenord, enrollar TOTP. Först nu fungerar `super_admin`-rättigheterna (kräver aal2).
5. Fler admins: bjuds in via appens användarhantering → edge function `admin-invite-user` (kräver `users.manage` + aal2) som skapar kontot och roller. `guard_role_assignment` hindrar att någon utan `*` delar ut `super_admin`/`roles.manage`.
6. Nödläge (bruten MFA, låst ute): operatören kör SQL direkt som DB-ägare på servern (`private.bootstrap_first_admin` returnerar false om super_admin redan finns, så nödåtgärd = `update core.role_assignments`/ta bort MFA-faktor via admin-API). Dokumenteras i `docs/runbooks/break-glass.md`.

### 3.6 Funktionärer utan e-post (PIN på delade enheter)

**Modell**
- Varje funktionär är en `core.persons`-rad. Den som ska kunna logga in får också ett **skuggkonto** i `auth.users` (`email = <person-uuid>@staff.invalid`, `app_metadata.kind = 'staff'`, inget lösenord) och en `core.profiles`-rad. Skuggkontot kan inte logga in med lösenord (inget lösenord finns, `GOTRUE_EXTERNAL_EMAIL_ENABLED` till trots eftersom adressen inte är nåbar).
- Funktionären får en **funktionärskod** (6 tecken, `A–Z0–9`, tryckt på namnbricka/armband) och en **6-siffrig PIN** som genereras av systemet (inte valbar), visas en gång för personalansvarig och roteras per event. PIN gäller bara tillsammans med koden, så en angripare måste gissa både kod (ca 2 miljarder kombinationer) och PIN.
- PIN-hash: `bcrypt(HMAC-SHA256(pepper, pin))`, `cost 10`, lagrad i `private.pin_credentials`. Pepper ligger som secret i edge function-miljön, inte i databasen: en stulen DB-dump räcker inte för att bruteforcea PIN offline. (6 siffror = 1 miljon kombinationer, så skydd mot offline-attack **måste** komma från pepper + låsning.)
- Behörighet för PIN-konton: bara roller utan `requires_mfa`, dvs `staff_member`, `bar_staff`, `warehouse`, `kitchen`, `serving_manager`, `ledger_operator`, `planner`, `staff_manager`. De kan inte ändra roller, hantera användare eller publicera.

**Flöde `auth-pin-login` (edge function, Deno)**
1. Klienten (surfplatta) skickar `{ device_secret, login_code, pin }` med anon-nyckel.
2. Funktionen slår upp enheten via `sha256(device_secret)` (`core.devices.secret_hash`, `revoked_at is null`, rätt `event_id`). Okänd/spärrad enhet ⇒ generiskt fel.
3. Rate limit (tabell `private.auth_attempts` + proxy): max 10 misslyckade försök per enhet per 10 min, max 30 per IP per timme, och 5 fel per person ⇒ 15 min spärr (i `private.verify_pin`). Alla svar är lika långsamma och har samma felmeddelande ("Fel kod eller PIN") för att inte läcka vilka koder som finns.
4. `private.verify_pin(person_id, hmac(pin))`. Vid träff: `auth.admin.generateLink({ type: 'magiclink', email: shadow_email })` och direkt `verifyOtp({ token_hash, type: 'email' })` server-side. Det ger en **riktig GoTrue-session** (access + refresh token, återkallbar, loggad) utan att skapa något lösenord.
5. Svar: `{ access_token, refresh_token, expires_at }`; klienten anropar `supabase.auth.setSession`.
6. Logga försöket i `private.auth_attempts` och `audit.log` (system-actor) vid lyckad inloggning.

Sessionsregler på delade enheter: klientens inaktivitetstimer (t.ex. 5 min) kör `signOut({ scope: 'local' })`; servern har 12 h timebox. "Byt funktionär" = utloggning + ny PIN-inloggning. PIN-sessioner läggs inte i `localStorage` på delade enheter: använd `sessionStorage`-lagring i supabase-js (`auth: { storage: sessionStorage }`) för PIN-läge.

**Skiss (förkortad)**

```ts
// supabase/functions/auth-pin-login/index.ts
import { createClient } from 'npm:@supabase/supabase-js@2';
import postgres from 'npm:postgres@3';

const admin = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!,
  { auth: { persistSession: false, autoRefreshToken: false } });
const sql = postgres(Deno.env.get('EDGE_AUTH_DB_URL')!, { max: 2 }); // roll edge_auth, ej superuser
const PEPPER = new TextEncoder().encode(Deno.env.get('PIN_PEPPER')!);

const hex = (b: ArrayBuffer) => [...new Uint8Array(b)].map(x => x.toString(16).padStart(2, '0')).join('');
async function hmac(pin: string) {
  const key = await crypto.subtle.importKey('raw', PEPPER, { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']);
  return hex(await crypto.subtle.sign('HMAC', key, new TextEncoder().encode(pin)));
}
async function sha256(s: string) { return hex(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(s))); }
const fail = () => new Response(JSON.stringify({ error: 'Fel kod eller PIN' }), { status: 401 });

Deno.serve(async (req) => {
  const { device_secret, login_code, pin } = await req.json().catch(() => ({}));
  const ip = req.headers.get('x-forwarded-for')?.split(',')[0]?.trim() ?? null;
  if (![device_secret, login_code, pin].every(v => typeof v === 'string')) return fail();
  if (!/^[A-Z0-9]{6}$/.test(login_code) || !/^\d{6}$/.test(pin)) return fail();

  const [dev] = await sql`select id, event_id from core.devices
     where secret_hash = ${await sha256(device_secret)} and revoked_at is null and kind = 'staff_tablet'`;
  const [{ n }] = await sql`select count(*)::int n from private.auth_attempts
     where kind = 'pin' and not success and logged_at > now() - interval '10 minutes'
       and (subject = ${dev?.id ?? 'none'} or ip = ${ip})`;
  if (!dev || n >= 10) return fail();

  const [cred] = await sql`select pc.person_id, p.profile_id, u.email
     from private.pin_credentials pc join core.persons p on p.id = pc.person_id and p.active
     join auth.users u on u.id = p.profile_id where pc.login_code = ${login_code}`;
  const [{ ok }] = await sql`select private.verify_pin(${cred?.person_id ?? crypto.randomUUID()}, ${await hmac(pin)}) as ok`;
  await sql`insert into private.auth_attempts (kind, subject, ip, success) values ('pin', ${dev.id}, ${ip}, ${!!(cred && ok)})`;
  if (!cred || !ok) return fail();

  const { data: link } = await admin.auth.admin.generateLink({ type: 'magiclink', email: cred.email });
  const { data: sess, error } = await admin.auth.verifyOtp({ token_hash: link!.properties!.hashed_token, type: 'email' });
  if (error || !sess.session) return fail();
  await sql`update core.devices set last_seen_at = now() where id = ${dev.id}`;
  return Response.json({ access_token: sess.session.access_token, refresh_token: sess.session.refresh_token,
                         expires_at: sess.session.expires_at });
});
```

DB-rollen `edge_auth` (LOGIN, `NOBYPASSRLS`, ej superuser) får bara: `USAGE` på `private`, `core`, `auth` (läsa `auth.users.email` via en vy `private.shadow_emails` är bättre än direktåtkomst; välj vy i implementationen), `EXECUTE` på `private.verify_pin/set_pin`, `SELECT` på `core.devices` (inkl. `secret_hash`), `INSERT/SELECT` på `private.auth_attempts`, `UPDATE (last_seen_at)` på `core.devices`.

**Rotation och bortkoppling:** `auth-pin-set` (kräver `staff.ledger.write` eller `users.manage`) genererar ny kod/PIN och anropar `private.set_pin`. Avslutar man en funktionär: `profiles.active=false` (stoppar `has_permission`), `auth.admin.updateUserById(ban_duration)` och `signOut(global)`.

### 3.7 Enheter: kiosk/display (köksdisplay, bardisplay, schemaskärm, TV)

**Mål:** en skärm som hänger på en vägg ska kunna visa data utan att någon skriver PIN, utan att kunna *göra* något annat än läsa, och kunna spärras på 30 sekunder om den stjäls.

1. **Registrering:** admin skapar en enhet i appen (`core.devices`: namn, `kind`, `location_id`, `event_id`). Edge function `device-create` genererar en engångskod (8 tecken, giltig 10 min, hashad i `enrollment_code_hash`) och visar den som QR/URL: `https://personal.asedatruckmeet.se/enroll?c=…`.
2. **Enrollment:** displayen öppnar URL:en. Edge function `device-enroll` verifierar koden (engångs, rate-limit), skapar skuggkonto (`kind='device'`), tilldelar enhetsrollen (`display_kitchen` osv.), genererar en **enhetshemlighet** (256 bit slump), sparar `sha256` i `secret_hash`, och returnerar hemligheten *en gång*. Displayen sparar den i `localStorage`/Capacitor Preferences (kiosk-läge, ingen användare kan nå den).
3. **Session:** `device-session` byter hemlighet mot en GoTrue-session (samma generateLink/verifyOtp-teknik) med 1 h access token + refresh; klienten förnyar automatiskt. Allt som visas hämtas med den sessionen, så **RLS gäller** (`display.kitchen` ger SELECT på `bar.kitchen_orders`, inget mer).
4. **Spärr:** `update core.devices set revoked_at = now()` (kräver `devices.manage`) + trigger/edge function som bannar skuggkontot och anropar `auth.admin.signOut(global)`. Nästa token-förnyelse misslyckas ⇒ skärmen blir tom inom ≤ 1 h (kortare, t.ex. 15 min, om `GOTRUE_JWT_EXP` sätts lägre för enhetsklienten via egen refresh-takt).
5. **Staff-tablets** (`kind='staff_tablet'`) registreras på samma sätt; deras hemlighet används bara för `auth-pin-login`, inte för datatillgång.

Riskhantering: enhetshemligheten ger endast läsrätt till det displayens roll medger. Därför ska *inga* personuppgifter ligga i datamängder som displayroller kan läsa (schemaskärmen visar förnamn + position via en vy `staff.v_schedule_display` med begränsade kolumner, inte hela `persons`).

### 3.8 Magic link / e-postkod
- Funktionärer med e-post: `signInWithOtp({ email, options: { shouldCreateUser: false } })`. Eftersom signup är avstängd kan bara redan skapade användare logga in. E-postkod (6 siffror) fungerar bättre än länk i Capacitor-appar och på delade enheter.
- Länkens `redirectTo` måste finnas i `GOTRUE_URI_ALLOW_LIST`. På mobil används universal links/`capacitor://localhost`.
- Kortare livslängd för OTP (`GOTRUE_MAILER_OTP_EXP=900`, 15 min) och `GOTRUE_SECURITY_...` rate limits per e-post.

### 3.9 JWT-claims och custom access token hook (valfritt)
- Standardclaims räcker för MVP: `sub`, `role=authenticated`, `aal`, `amr`, `app_metadata.kind`.
- Senare (fas 4+): en **Custom Access Token Hook** (`pg-functions://postgres/private/custom_access_token_hook`) lägger `perms` (lista) i JWT så att klienten slipper en extra anrop. Backend ska ändå inte lita på `perms` utan slå upp i `role_assignments` (enda sanningen, direkt återkallbar), så hooken är enbart UI-optimering.

### 3.10 Besökare/truckägare (fas 2)
Öppna `signInWithOtp` med `shouldCreateUser: true` **först** när (a) captcha (hCaptcha/Turnstile via `GOTRUE_SECURITY_CAPTCHA_*`) är på, (b) per-e-post- och per-IP-rate limit är verifierat, och (c) ett `before-user-created`-hook/edge-flöde skapar kontot som `kind='visitor'`. Alternativt att kontot skapas av `truckmeet-account-start` efter verifierad Pretix-order. Besökare får ingen roll; de äger bara rader via `owner_id = auth.uid()`.

---

## 4. Roller och behörigheter

### 4.1 Modell
```
permissions(key)            'sponsor.write', 'cms.publish', 'staff.ledger.read', '*' ...
roles(key, requires_mfa)    super_admin, event_admin, content_editor, ...
role_permissions(role, perm)
role_assignments(profile_id, role_id, event_id NULL|uuid, valid_from, valid_to, revoked_at)
has_permission(perm, event_id default null) -> boolean   (security definer, stable)
```
- `event_id null` på tilldelningen = gäller alla event (global). `event_id = X` = gäller bara det eventet. `has_permission('x', null)` kräver global tilldelning; `has_permission('x', E)` godtar global *eller* E-specifik.
- Tidsstyrda roller (`valid_from/to`): "barpersonal fredag–söndag" utan manuell städning.
- `requires_mfa` på rollen ⇒ `has_permission` kräver `aal2` i JWT.
- `'*'` är jokertecken för super_admin.
- Rolldefinitionerna (vilka permissions en roll har) är **data**, seedade i migrationen, och kan ändras av `roles.manage` utan kodändring. Systemroller (`is_system`) kan inte raderas/ändras av API-användare.
- Skydd mot privilegieeskalering: trigger `guard_role_assignment` (bilaga).

### 4.2 Roller och deras rättigheter (seed i bilagan)

| Roll | MFA | Kärnbehörigheter |
|---|---|---|
| `super_admin` | ja | `*` |
| `event_admin` | ja | event, användare/enheter, personer, media, cms (inkl. publicera), sponsor (inkl. publicera), planering, schema, personalliggare, bar/kök, biljetter (läs), truck-moderering, audit |
| `content_editor` | ja | `cms.read/write`, media |
| `content_publisher` | ja | + `cms.publish` |
| `sponsor_manager` | ja | `sponsor.*`, media |
| `ticket_admin` | ja | `ticketing.read/write` |
| `planner` | nej | `planning.*`, `staff.schedule.*` |
| `staff_manager` | nej | schema, personalliggare (läs/skriv), personregister |
| `truck_moderator` | nej | `truck.moderate` |
| `bar_staff` | nej | `bar.request.create` |
| `warehouse` | nej | `bar.request.read/fulfil`, `bar.products.write` |
| `kitchen` | nej | `bar.kitchen.read/write`, skapa förfrågan |
| `serving_manager` | nej | läs förfrågningar/kök/schema, hantera förfrågningar |
| `staff_member` | nej | eget schema, in/utstämpling, skapa förfrågan |
| `ledger_operator` | nej | personalliggare läs/skriv |
| `display_kitchen/schedule/exhibition` | nej | endast `display.*` (+ `staff.schedule.read` för schemaskärm) |

**Mappning från barorders `UserRole`:** `admin` → `event_admin` (+ `super_admin` för Oscar), `barpersonal` → `bar_staff`, `lager` → `warehouse`, `personal` → `staff_member`, `serveringsansvarig` → `serving_manager`, `kitchen` → `kitchen`, `kitchen_display` → `display_kitchen`, `schedule_display` → `display_schedule`, `exhibition_display` → `display_exhibition`, `event_planning` → `planner`, `staff_ledger` → `ledger_operator`. Klientens "expandera admin till alla roller" försvinner; en person kan ha flera tilldelningar och UI:t väljer vy utifrån permissions.

### 4.3 RLS-mönster med exempel

Alla exempel finns som körbar SQL i bilagan (avsnitt 7). Grundregler: (1) `ENABLE ROW LEVEL SECURITY` på varje tabell, (2) wrappa funktionsanrop som `(select core.has_permission(...))` så att planeraren cachar resultatet (initPlan) när argumenten är konstanta, (3) index på kolumner som policyn filtrerar på (`event_id`, `person_id`, `created_by`), (4) **kolumn-grants** begränsar *vilka kolumner* klienten får skriva (RLS styr bara rader), (5) policyer per kommando (inte `FOR ALL`) när select- och skrivregler skiljer sig.

| # | Mönster | Används för | Exempel i bilagan |
|---|---|---|---|
| A | **Behörighet per event** `has_permission(p, event_id)` | allt per-event | alla tabeller |
| B | **Publicerbart innehåll**: skriv med `*.write`, publicera med `*.publish` (trigger), anon via `pub`-vy | `cms.*`, `sponsor.sponsorships`, `event.program_items` | `cms.news_articles`, `sponsor.sponsorships`, `pub.news`, `pub.sponsors` |
| C | **Egna rader**: `created_by = auth.uid()` eller `person_id` ägs av mig | förfrågningar, in/utstämpling, truckägarens profil | `bar.requests`, `staff.ledger_entries` |
| D | **Append-mest/ingen radering**: bara INSERT + smalt UPDATE-grant, inget DELETE | personalliggare, audit | `staff.ledger_entries` |
| E | **Display = enbart SELECT** via roll `display_*` | köksskärm, schemaskärm | `bar.kitchen_orders` (`display.kitchen`) |
| F | **Barn ärver förälder**: `exists (select 1 from parent where id = child.parent_id)` (föräldern filtreras av sin egen RLS) | `request_items`, `shift_assignments`, `profile_media` | `bar.request_items` |
| G | **Anon skriver bara via funktion/edge** (röstning, registrering): ingen INSERT-grant till anon | `truck.votes`, formulär | se 4.4 |
| H | **Hemligheter i `private`** + `security definer`-funktioner endast för service_role | PIN, tokens | `private.verify_pin` |

**Exempel: truckägare (fas 2, mönster C + B)**
```sql
-- truck.profiles: ägare ser/ändrar sitt utkast, moderator godkänner, anon ser godkänt via pub.trucks
create policy trucks_owner_select on truck.profiles for select to authenticated
  using (owner_id = (select auth.uid()) or (select core.has_permission('truck.moderate', event_id)));
create policy trucks_owner_insert on truck.profiles for insert to authenticated
  with check (owner_id = (select auth.uid()) and status = 'incomplete');
create policy trucks_owner_update on truck.profiles for update to authenticated
  using (owner_id = (select auth.uid()) and status in ('incomplete','rejected','pending_approval'))
  with check (owner_id = (select auth.uid()) and status in ('incomplete','pending_approval'));  -- ägaren kan aldrig själv sätta 'approved'
create policy trucks_moderate on truck.profiles for update to authenticated
  using ((select core.has_permission('truck.moderate', event_id)))
  with check ((select core.has_permission('truck.moderate', event_id)));
```

**Exempel: sponsoravtal (privat)**: `sponsor.agreements` har bara policy `sponsor.read`/`sponsor.write`, aldrig i `pub`; filer i bucket `private-docs`.

### 4.4 Anon-läsning och anon-skrivning

- **Läsning:** enbart via `pub`-vyer (bilaga avsnitt 8): `pub.events`, `pub.news`, `pub.sponsors`; fler vyer skapas i samma stil (`pub.artists`, `pub.program`, `pub.faq`, `pub.gallery`, `pub.trucks` med bara godkända profiler och kolumner utan `registrationData`/e-post, `pub.map_pois`, `pub.site_settings`). Anon-roll har aldrig grants på basetabeller.
- **Cache/prestanda:** `pub`-vyer är läsintensiva; sätt `Cache-Control` via proxy för `GET /rest/v1/…?…` (korta TTL 30–60 s) så att trafik vid biljettsläpp inte når Postgres.
- **Skrivning av anon (röstning, kontaktformulär):** `truck.cast_vote(poll_id, truck_id, voter_token)` som `security definer`-RPC med: poll öppen (`opens_at/closes_at`), max röster, verifiering enligt `verification_mode` (e-post/biljett via edge function), dedupe via `unique(poll_id, voter_hash, truck_id)`, och rate limit i edge/proxy. Ingen `INSERT`-policy för anon på `truck.votes`. (Dagens `WITH CHECK (true)` tas bort.)

### 4.5 Frontend-kontrakt
- RPC `core.my_permissions(p_event uuid default null) returns text[]` (security definer, returnerar bara anroparens egna). UI använder den för att visa/dölja menyer; det är **inte** säkerhet, bara UX.
- Supabase-klienten i appen anropar alltid som inloggad användare; **service_role-nyckeln används aldrig i frontend**.

---

## 5. Gemensamma kärnentiteter och hur modulerna använder dem

| Entitet | Beskrivning | Används av |
|---|---|---|
| `core.events` | ett år/evenemang; `stage`, datum, `is_current` (max ett) | allt per-event har `event_id`; hemsidan visar `pub.events` |
| `core.profiles` | inloggningsidentitet (1:1 `auth.users`), `kind`, `active` | rollstilldelningar, `created_by`, audit |
| `core.persons` | människa i registret: funktionär, kontaktperson, artistkontakt, förare. `profile_id` valfri | `staff.*`, `sponsor.sponsorships.contact_person_id`, `truck.profiles` (förare), planering (ansvarig) |
| `core.organizations` | företag/förening/myndighet; `kinds[]` = {sponsor, exhibitor, supplier, authority, club} | `sponsor.sponsorships`, `event.exhibitor_slots`, inköp |
| `core.locations` | platser med `kind` (bar, kök, lager, scen, entré ...), hierarkiska, valfritt per event | `bar.requests`, `staff.shifts`, `event.program_items` (scen), karta |
| `core.files` | metadata för Storage-objekt, bucket/path, mime, storlek, alt, credit | logotyper, nyhetsbilder, galleri, planeringsbilagor, avtal |
| `core.devices` | registrerade displayer/surfplattor | auth, personalliggare (`device_id`), köksdisplay |
| `core.push_endpoints`, `core.notifications` | pushmål och notiser (avsnitt 8) | bar, staff, planering |
| `core.settings` | nyckel/värde per event eller global (ej hemligheter) | alla |

Designprinciper: (1) *en* sanning per begrepp, (2) moduler äger sina egna tabeller men refererar kärnan med FK, (3) personuppgifter finns bara i `core.persons` (+ `truck.profiles` för besökare), så GDPR-radering/export är en enda plats, (4) `organizations` återanvänds så att "VIBO Fastigheter" som sponsor 2026 och leverantör 2027 är samma rad.

---

## 6. Audit log via triggers

- `audit.log` är append-only (triggers nekar UPDATE/DELETE/TRUNCATE; inga grants utöver SELECT för `audit.read`).
- `audit.attach('schema.tabell', array['kolumn att utelämna'], <revisioner boolean>)` sätter en generisk `AFTER INSERT OR UPDATE OR DELETE`-trigger (namnet börjar på `zz_` så att den körs sist). Loggar: vem (`auth.uid()` eller `app.actor_id` när en edge function agerar för någon), vad, `old_data/new_data`, `changed_keys`, `event_id`, klient-IP från `x-forwarded-for`.
- Utelämna hemligheter via argumentlistan (`secret_hash`, `enrollment_code_hash`). `private.*` loggas inte med radinnehåll.
- Edge functions med service_role sätter aktören: `select set_config('app.actor_id', '<uuid>', true)` i samma transaktion.
- Volym: loggas bara på tabeller som spelar roll (se `audit.attach`-listan i bilagan); chatt, push och köksorder loggas inte rad för rad. Partitionering per år kan läggas till när tabellen passerar ~5 miljoner rader; retention 3 år (personalliggare 2 år enligt lag, verifiera aktuell lagstiftning, SFL 39 kap.).
- Inloggningar och misslyckade försök: GoTrues `auth.audit_log_entries` används för e-postinloggningar; PIN-försök loggas i `private.auth_attempts` (rensas efter 30 dagar via `pg_cron`).
- UI: adminvy "Historik" läser `audit.log` filtrerat på `schema_name/table_name/row_id`.

## 7. Versionering och publicering (generiskt mönster)

**Nivå 1 (alla publicerbara tabeller):** kolumnerna `status core.publish_status ('draft'|'published'|'archived')`, `published_at`, valfritt `publish_at` (schemalagd). Trigger `core.guard_publish('<perm>.publish')`:
- skriv utkast kräver `*.write` (RLS);
- ändra `status` *till eller från* `published` kräver `*.publish` (trigger, SQLSTATE 42501);
- `published_at` sätts första gången.
Anon läser via `pub`-vy som filtrerar `status='published' and (publish_at is null or publish_at <= now())`.

**Nivå 2 (historik/återställning):** `audit.attach(tabell, '{}', true)` sparar fullständig radsnapshot per ändring i `audit.revisions (version 1,2,3 ...)`. UI visar historik och "återställ version" (en RPC `cms.restore_revision(table, id, version)` som skriver tillbaka som ny utkastversion, aldrig direkt som publicerad).

**Nivå 3 (utkast av publicerat, "draft på live-sida"), endast vid behov:** kolumnen `draft_data jsonb`. Redaktören sparar i `draft_data`; "Publicera" kopierar `draft_data` → ordinarie kolumner via RPC `…publish_draft(id)` (`*.publish`). Införs för `cms.pages` och startsidan, inte för listor som nyheter.

**Förhandsgranskning:** utkast visas för behöriga via admin-appen (läser basetabell med RLS), inte via publik token. Hemsidan får ingen preview-token (Prismas `previewToken` utgår) om man inte uttryckligen vill ha delningsbara utkast, då görs det som kortlivad signerad URL från en edge function.

**Tvåstegsgodkännande (senare):** `status` utökas med `in_review`; `*.publish` kräver att granskare ≠ skapare.

## 8. Realtime och push

**Realtime (Postgres Changes)** för MVP:
- Tabeller i `supabase_realtime`-publikationen: `bar.requests`, `bar.kitchen_orders`, `staff.messages`, `staff.shifts` (schemaskärm). Bilagan lägger till de två första.
- RLS gäller för Realtime: klienten får bara events för rader den får SELECT på. Det är därför displayer måste ha egna JWT med `display.*`.
- `ALTER TABLE … REPLICA IDENTITY FULL` på tabeller där klienten filtrerar på UPDATE/DELETE-kolumner utöver PK (köksorder).
- Klient: `supabase.channel('kitchen').on('postgres_changes', { event: '*', schema: 'bar', table: 'kitchen_orders', filter: 'event_id=eq.<id>' }, …)`. Skriv alltid `schema` explicit eftersom allt ligger utanför `public`.
- Reconnect/offline: klienten ska vid återanslutning göra en full refetch (Realtime garanterar ingen replay). Visa "anslutning bruten" tydligt på displayer.
- **Senare:** byt till *Broadcast from Database* (`realtime.broadcast_changes` i trigger + privata kanaler med policy på `realtime.messages`) när antal samtidiga klienter eller RLS-kostnaden växer (> ca 200 anslutningar).

**Push (Web Push + APNs/FCM):**
```sql
-- core.push_endpoints: ersätter push_subscriptions + native_push_tokens
create table core.push_endpoints (
  id uuid primary key default gen_random_uuid(),
  profile_id uuid not null references core.profiles(id) on delete cascade,
  kind text not null check (kind in ('webpush','apns','fcm')),
  endpoint text not null,                 -- webpush: URL, native: token
  keys jsonb,                             -- webpush: {p256dh, auth}
  user_agent text, active boolean not null default true,
  created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
  unique (kind, endpoint)
);
-- RLS: en användare hanterar bara sina egna endpoints (mönster C); edge function (service_role) läser alla.
```
- Mottagarval sker på **behörighet/roll i event**, inte på en `role text` i subskriptionen: edge function `notify` frågar `role_assignments` (aktiva) efter vilka profiler som ska få en notis om `bar.requests` av typ `restock` (t.ex. `bar.request.fulfil`).
- Trigger: `AFTER INSERT ON bar.requests` ⇒ `pg_net.http_post` (eller Supabase Database Webhook) till edge function `notify` med ett delat secret i header. Edge function validerar secret, deduplicerar (notis-id), skickar webpush (VAPID) och FCM/APNs, och inaktiverar döda endpoints (410/404).
- `core.notifications(id, profile_id, title, body, data, read_at, created_at)` ger in-app-lista och spårbarhet; push är bara leveransvägen.
- VAPID privata nyckel, FCM service account och APNs-nyckel ligger **endast** som secrets i edge-miljön. Befintlig `notify-request` flyttas till nya repot, byter från att läsa `users.role` till rolloppslag och döps om `notify`.

## 9. Storage-buckets och policys

| Bucket | Publik | Skrivning | Läsning | Gränser |
|---|---|---|---|---|
| `public-media` | ja | `media.write` | alla (CDN/proxy-cache) | 5 MB, jpeg/png/webp (inte svg, XSS-risk) |
| `private-docs` | nej | `sponsor.write` (+ andra per mapp) | `sponsor.read` via signerad URL (≤ 1 h) | 20 MB, pdf/jpeg/png |
| `staff-uploads` | nej | `planning.write`, `staff.schedule.write` | `planning.read` | 10 MB |
| `truck-uploads` | nej | ägaren, i mappen `{auth.uid()}/…` | ägaren + `truck.moderate` | 8 MB, jpeg/png/webp |

- Sökvägskonvention: `{event_slug}/{modul}/{uuid}.{ext}` (public-media), `{auth.uid()}/{uuid}.{ext}` (truck-uploads). Policy för ägare: `(storage.foldername(name))[1] = (select auth.uid())::text`.
- Varje uppladdning registreras i `core.files` (metadata, alt-text, credit). Radering av en `files`-rad raderar objektet via trigger/edge function (ingen föräldralös fil).
- Godkänd truckbild kopieras av edge function `truck-approve` från `truck-uploads` till `public-media` (publik URL först efter moderering).
- Filtyp valideras på servern (bucketens `allowed_mime_types` + magic-bytes-kontroll i edge function för truckbilder). Bilder skalas/konverteras till webp av edge function eller `imgproxy` (Supabase image transformation finns i self-hosted-stacken via imgproxy-containern).
- Bilagan skapar `public-media` och `private-docs` samt policyer inuti ett `DO`-block som hoppar över om `storage` saknas. Befintlig bucket `truckmeet-media` flyttas (import i avsnitt 10.3) och tas bort; dess "alla authenticated får skriva"-policyer försvinner.

---

## 10. Mappning från nuvarande tabeller och dataimport

### 10.1 barorder (15 tabeller) till nytt schema

| # | Gammal tabell (kolumner i urval) | Ny tabell | Kommentar |
|---|---|---|---|
| 1 | `users` (name, pin, role, roles[], username, password_hash, active) | `core.persons` + `core.profiles` + `auth.users` (skuggkonto) + `core.role_assignments`; `private.pin_credentials` | **PIN och lösenordshash migreras inte** (osaltad SHA-256/klartext). Nya funktionärskod + PIN genereras. `role/roles` → tilldelningar (4.2). Delade konton ("Kök", "Köksskärm gäster", "Schemaskärm", "Utställningsservice TV", "Personalliggare", "Personalansvarig", "Admin") blir **enheter** (`core.devices`) eller riktiga personer, inte personkonton. |
| 2 | `locations` (name, active, sort_order) | `core.locations` (`kind='bar'`, `event_id` = aktuellt) | behåll uuid för enkel mappning |
| 3 | `products` (name, category, unit, active, sort_order) | `bar.products` (+ `event_id null` = återanvändbar katalog) | behåll uuid; lagersaldo/`stock` kommer senare |
| 4 | `restock_requests` (user_id, location_id, priority, request_type, note, status) | `bar.requests` (`created_by` = profil, `request_type`, `priority`, `status`) | statusvärden `mottagen` m.fl. behålls; **historik importeras inte** om det är testdata (fråga användaren, 13.) |
| 5 | `restock_request_items` (request_id, product_id, quantity) | `bar.request_items` | FK till `bar.products` läggs i modulmigrationen |
| 6 | `kitchen_orders` (order_number, status, created_by, dismissed_at) | `bar.kitchen_orders` | importeras normalt inte (flyktig data) |
| 7 | `schedule_entries` (day text, position text/position_id, start_time/end_time text, required_count, assigned_names[], assigned_staff_ids[], note, active) | `staff.shifts` (`starts_at/ends_at timestamptz`, `position_id`, `location_id`, `required_count`, `note`) + `staff.shift_assignments (shift_id, person_id)` | `day`+`start_time` konverteras till timestamptz mot eventets datum; `assigned_staff_ids` (text[] utan FK) blir rader i `shift_assignments`; `assigned_names` används endast som reserv om id saknas |
| 8 | `schedule_positions` (name, active, sort_order) | `staff.positions` | |
| 9 | `schedule_people` (name, preferred_day, available_start/end, friday_*, saturday_*, note) | `core.persons` (namn) + `staff.availability (person_id, event_id, day, from_time, to_time)` | `friday_*`/`saturday_*` blir två rader per person; dubbletter mot `users` slås ihop på namn (manuell granskning) |
| 10 | `staff_ledger_entries` (schedule_person_id, schedule_entry_id, name, role, day, position, check_in_at, check_out_at, created_by) | `staff.ledger_entries` (`person_id`, `position_name`, `shift_id`, `check_in_at/out_at`) | `name` är fritext: matchas mot `persons` eller skapar ny person. **Om posterna är verkliga från genomfört event ska de importeras och bevaras** (lagkrav på bevarande, kontrollera aktuell lag); annars hoppas de över |
| 11 | `planning_tasks` (title, description, status, assignee_id, due_date, priority, tags[], checklist jsonb, attachments jsonb, archived) | `event.planning_tasks` (+ `event.planning_boards`) | `assignee_id` → `assignee_person_id`; `attachments` (jsonb med url:er) → `core.files` + storage `staff-uploads` |
| 12 | `shopping_items` (product_name, quantity, store, assignee_id, purchased, archived, note) | `event.shopping_items` | |
| 13 | `admin_chat_messages` (user_id, target_role, message) | `staff.messages` (`target_role_key`, `sender_id`) | importeras inte (flyktig); `target_role` text → `roles.key` |
| 14 | `push_subscriptions` (user_id, role, endpoint, p256dh, auth) | `core.push_endpoints` (`kind='webpush'`) | importeras **inte**: klienterna måste ändå återregistrera mot ny VAPID/ny identitet |
| 15 | `native_push_tokens` (user_id, role, platform, token) | `core.push_endpoints` (`kind` = `apns`/`fcm`) | som ovan |

### 10.2 hemsidan (`truckmeet`) till nytt schema

Bolt/snake_case-tabeller (de som används):

| Gammal | Ny | Kommentar |
|---|---|---|
| `events` (+ hero_*, cta_*, stat_*) | `core.events` + `cms.event_content (event_id pk, hero_title, hero_subtitle, hero_badge, hero_image_id, hero_video_url, countdown_*, cta_*, stats jsonb)` | `status` → `stage`, `start_date/end_date` → `starts_at/ends_at`, `location` → plats-rad |
| `site_settings` (singleton) | `cms.site_settings` (singleton) | |
| `sponsors` (tier main/platinum/gold/silver/bronze, logo_url, display_order, is_active) | `core.organizations` + `sponsor.sponsorships` + `sponsor.tiers` | `is_active` → `status`; `logo_url` → `core.files`; tier-kod → `sponsor.tiers` (se 10.4) |
| `artists` | `event.artists` (+ valfri `persons`/`organizations`) | |
| `program_items` (stage text, artist text) | `event.program_items` (`location_id` för scen, `artist_id`) | |
| `news_articles` | `cms.news_articles` (`is_published` → `status`) | |
| `faq_categories`, `faq_questions` | `cms.faq_categories`, `cms.faq_items` | |
| `gallery_albums`, `gallery_images` | `cms.gallery_albums`, `cms.gallery_images` (+ `core.files`) | |
| `history_items`, `aftermovies`, `visit_info_sections` | `cms.history_items`, `cms.aftermovies`, `cms.visit_info_sections` | |
| `pretix_orders` | `ticketing.orders` (+ `order_positions`, `order_links(profile_id, order_id)`) | **ingen publik läsning**; ägarkoppling via `order_links` (verifierad via e-postkod) |
| `trucks`, `truck_images` | `truck.profiles` (`owner_id`), `truck.profile_media` | statusvärden (`incomplete … hidden`) behålls |
| `votes`, `vote_settings` | `truck.votes` (insert endast via RPC), `truck.polls` | |
| `map_pois`, `map_routes` | `event.maps`, `event.map_pois`, `event.map_routes` | |
| `qr_codes` | `event.qr_signs` | |
| `admin_users` | ersätts av `core.role_assignments` | |
| bucket `truckmeet-media` | bucket `public-media` | objekten flyttas, se 10.3 |

Prisma-stil (`"Event"`, `"User"`, `"Session"`, `"MagicLinkToken"`, `"CmsPage"`, `"MediaAsset"`, `"PartnerTier"`, `"Partner"`, `"Exhibitor"`, `"TruckProfile"`, `"PretixOrderReadModel"` …): används inte av koden och **importeras inte**. Begreppen lever vidare: `PartnerTier`→`sponsor.tiers`, `Exhibitor`→`event.exhibitor_slots`+`organizations`, `PretixSettings`→`ticketing.settings` (API-token lagras **aldrig** i databasen, bara i edge-secrets), `PretixWebhookEvent`→`ticketing.webhook_events`, `IntegrationError`→`ticketing.integration_errors`, `AuditLog`→`audit.log`, `Role`-enum → `core.roles`.

### 10.3 Importstrategi

**Princip:** importen körs med `service_role`/DB-ägare (alla `guard_*`-triggers släpper igenom när `auth.uid()` är null), är **idempotent** (upsert på naturliga nycklar `slug`/uuid) och skriver en rad per objekt i `legacy.import_map (source, old_id, new_table, new_id)` så att körning kan upprepas och beroenden slås upp.

Ordning: `core.events` → `locations` → `organizations` → `files` (upload) → `sponsor.tiers` → `sponsor.sponsorships` → `persons` (+ profiler/PIN, separat steg) → `staff.*` → `bar.products` → `event.*`/`cms.*`.

**a) Sponsorer från `data/legacy-sponsors.json` (62 st: 1 platina, 1 huvud, 36 guld, 18 silver, 6 brons) + logotyper i `public/imported-sponsors/` (62 filer)**

```js
// scripts/import-legacy-sponsors.mjs  (körs från backend-repot, med SERVICE_ROLE_KEY i miljön)
import { createClient } from '@supabase/supabase-js';
import { readFile } from 'node:fs/promises';
import path from 'node:path';

const sb = createClient(process.env.SUPABASE_URL, process.env.SERVICE_ROLE_KEY, { auth: { persistSession: false } });
const core = sb.schema('core'), sponsor = sb.schema('sponsor');
const [src, logosDir, eventSlug] = [process.argv[2], process.argv[3], process.argv[4] ?? 'aseda-truckmeet-2026'];

const TIERS = [   // nyckel = tier-text i JSON
  ['Huvudpartner',  'huvudpartner',  10], ['Platinapartner', 'platinapartner', 20],
  ['Guldpartner',   'guldpartner',   30], ['Silverpartner',  'silverpartner',  40], ['Bronspartner', 'bronspartner', 50],
];
const mime = { '.webp': 'image/webp', '.png': 'image/png', '.jpg': 'image/jpeg', '.jpeg': 'image/jpeg' };

const { data: ev } = await core.from('events').select('id').eq('slug', eventSlug).single();
const tierId = {};
for (const [label, slug, rank] of TIERS) {
  const { data } = await sponsor.from('tiers')
    .upsert({ event_id: ev.id, slug, name: label, rank }, { onConflict: 'event_id,slug' }).select('id').single();
  tierId[label] = data.id;
}

const { sponsors } = JSON.parse(await readFile(src, 'utf8'));
let order = 0;
for (const s of sponsors) {
  const { data: org } = await core.from('organizations')
    .upsert({ slug: s.slug, name: s.name, website: s.websiteUrl || null, kinds: ['sponsor'] }, { onConflict: 'slug' })
    .select('id').single();

  let logoId = null;
  if (s.logoPath) {
    const file = path.join(logosDir, path.basename(s.logoPath));
    const bytes = await readFile(file).catch(() => null);
    if (bytes) {
      const key = `${eventSlug}/sponsors/${path.basename(file)}`;
      const ext = path.extname(file).toLowerCase();
      await sb.storage.from('public-media').upload(key, bytes, { contentType: mime[ext], upsert: true });
      const { data: f } = await core.from('files').upsert(
        { event_id: ev.id, bucket: 'public-media', path: key, mime_type: mime[ext], size_bytes: bytes.length, alt: s.name },
        { onConflict: 'bucket,path' }).select('id').single();
      logoId = f.id;
    }
  }
  await sponsor.from('sponsorships').upsert({
    event_id: ev.id, organization_id: org.id, tier_id: tierId[s.tier] ?? null,
    description: s.description ?? '', logo_id: logoId, sort_order: order++ * 10,
    status: 'draft',                        // alla som utkast; admin granskar och publicerar (Admin-sponsorsidan)
  }, { onConflict: 'event_id,organization_id' });
}
console.log(`Importerade ${sponsors.length} sponsorer som utkast`);
```
Noteringar: (1) `status='draft'` är medvetet: AGENTS.md planerar "admin-granskning" av sponsorer; (2) beskrivningarna för flera guldpartners innehåller kopierad text från andra partners (JSON-importen från gamla sidan, t.ex. JSC Koncernen innehåller Uppvidinge-texten), vilket granskningen ska rensa; (3) `sourceLogoUrl` finns som reserv om lokala filer saknas; (4) `.svg` tillåts inte i bucketen.

**b) barorder: stagingschema i stället för att läsa gammal DB live**

```bash
# 1. Dump (read-only, mot den gamla databasen) – endast data, endast tabellerna som ska importeras
pg_dump "$OLD_DB_URL" --data-only --no-owner --column-inserts \
  -t public.locations -t public.products -t public.schedule_positions -t public.schedule_people \
  -t public.schedule_entries -t public.planning_tasks -t public.shopping_items -t public.users \
  > tmp/barorder-data.sql
# 2. Läs in i staging-schema på NYA databasen (lokalt först)
psql "$NEW_DB_URL" -c 'create schema legacy_bar;' 
sed 's/public\./legacy_bar./g' tmp/barorder-data.sql | psql "$NEW_DB_URL"   # tabelldefinitioner skapas först från gamla migrationerna i legacy_bar
# 3. Transformera
psql "$NEW_DB_URL" -f scripts/import-barorder.sql
```

Skiss av `import-barorder.sql` (idempotent, uuid bevaras där det går):

```sql
set search_path = '';
create table if not exists legacy.import_map (source text, old_id text, new_id uuid, primary key (source, old_id));

-- platser
insert into core.locations (id, event_id, slug, name, kind, sort_order, active)
select l.id, core.current_event_id(), 'bar-' || regexp_replace(lower(l.name), '[^a-z0-9]+', '-', 'g'), l.name, 'bar', l.sort_order, l.active
from legacy_bar.locations l
on conflict (id) do nothing;

-- produkter
insert into bar.products (id, name, category, unit, active, sort_order)
select id, name, category, unit, active, sort_order from legacy_bar.products
on conflict (id) do nothing;

-- personer: schedule_people är personregistret; users med riktiga namn (ej delade konton) kompletteras manuellt
insert into core.persons (id, first_name, last_name, note)
select sp.id, split_part(sp.name, ' ', 1), nullif(substr(sp.name, length(split_part(sp.name, ' ', 1)) + 2), ''), sp.note
from legacy_bar.schedule_people sp
on conflict (id) do nothing;

-- pass: konvertera (day text, start_time text) -> timestamptz  (dag-mappning måste verifieras mot faktiska värden)
-- with d(day, date) as (values ('fredag', date '2026-08-21'), ('lördag', date '2026-08-22'))
-- insert into staff.shifts (id, event_id, position_id, starts_at, ends_at, required_count, note)
-- select e.id, core.current_event_id(), e.position_id,
--        ((d.date + e.start_time::time) at time zone 'Europe/Stockholm'),
--        ((d.date + e.end_time::time)   at time zone 'Europe/Stockholm'), e.required_count, e.note
-- from legacy_bar.schedule_entries e join d on lower(e.day) = d.day;
-- insert into staff.shift_assignments (shift_id, person_id)
-- select e.id, unnest(e.assigned_staff_ids)::uuid from legacy_bar.schedule_entries e;
```
(Datumen i kommentaren är exempel; verifiera värdena i `schedule_entries.day`, det finns ingen constraint i gamla migrationerna.)

**c) Verifiering efter import:** radantal gamla vs nya per tabell; inga `persons` utan namn; alla `shifts` har `ends_at > starts_at`; alla sponsorer har logotyp eller flagga; stickprov (10 st) manuellt i adminvyn; `select count(*) from audit.log` (importen ska synas som `system`).

**d) Import av användare/PIN:** körs separat, manuellt: `scripts/provision-staff.mjs` läser persons-lista, skapar skuggkonton + `private.set_pin` med slumpad kod/PIN, och skriver **en utskrivbar CSV (krypterad, raderas efter utdelning)**. PIN skrivs aldrig till logg eller audit.

### 10.4 Nivåkarta för sponsorer
JSON-tier → `sponsor.tiers`: Huvudpartner (rank 10), Platinapartner (20), Guldpartner (30), Silverpartner (40), Bronspartner (50). Det existerande Bolt-schemats `main/platinum/gold/silver/bronze` mappas på samma sätt (`main`→Huvud ...). Nivåer är data per event, inte enum, så att man kan lägga till "Mediapartner" utan migration.

---

## 11. Migrationsstrategi, repo och lokal miljö

### 11.1 Vilket repo äger migrationerna?

| Alternativ | För | Emot |
|---|---|---|
| **A. Separat backend-repo** (`aseda-platform`: `supabase/` + skript + CI) | Tydligt ägarskap; en pipeline för DB; frontends kan inte råka ändra schema; agenter som arbetar på frontend rör inte DB | Två-stegs-ändringar (schema först, sen frontend); typer måste synkas; tre repon att hålla i |
| B. Monorepo (`apps/web`, `apps/staff`, `packages/db`, `supabase/`) | Atomiska PR:er (schema + UI), delade typer och komponenter, en CI | Capacitor-app + Vite-sajt i samma repo kräver workspace-uppsättning; deploy-skripten (`deployment.config.json`, `deploy/`) och två git-historiker måste flyttas; större bytesinsats nu |
| C. Appen (`barorder`) äger migrationerna | Appen är ändå enda admin | Hemsidan beror på ett repo den inte äger; barorders historik innehåller osäkra seed-PIN |
| D. Hemsidan äger | Redan `supabase/migrations/` här | Fel riktning: hemsidan ska vara "ren läsyta" |

**Rekommendation: A nu, med option att gå till B.** Skäl: omstart från noll gör att ett nytt repo kostar lite; databasen är den delade kontraktytan, och risken är asymmetrisk (en felaktig migration eller policy drabbar båda frontends). Typer löses enkelt: `npm run gen:types` i backend-repot genererar `database.types.ts`, som kopieras/commitas i respektive frontend av ett skript, och CI i frontends kör `gen:types --check` mot staging-schema så att drift upptäcks. Om det blir mycket friktion (mer än ~1 PR/vecka som rör båda) flytta till monorepo (B) – migrationsfilerna är desamma.

Konsekvens: `supabase/` tas bort ur hemsidan och barorder när backend-repot är i bruk; deras gamla migrationer arkiveras i `backend/legacy/` (aldrig körda mot nya DB:n).

### 11.2 Mappstruktur (backend-repo)

```
aseda-platform/
├── supabase/
│   ├── config.toml                  # CLI: api.schemas = [pub, core, event, cms, staff, bar, sponsor, ticketing, truck, audit]
│   ├── migrations/
│   │   ├── 20270101000000_core_foundation.sql        # bilagan (schemas, core, rollmodell, audit, publicering)
│   │   ├── 20270102000000_cms.sql
│   │   ├── 20270103000000_sponsor.sql
│   │   ├── 20270104000000_event_program_map.sql
│   │   ├── 20270105000000_staff.sql
│   │   ├── 20270106000000_bar.sql
│   │   ├── 20270107000000_ticketing_truck.sql
│   │   ├── 20270108000000_storage_realtime_push.sql
│   │   └── 20270109000000_pub_views.sql
│   ├── functions/
│   │   ├── _shared/                 # cors, db, ratelimit, auth-helpers
│   │   ├── auth-pin-login/  auth-pin-set/  device-create/  device-enroll/  device-session/
│   │   ├── admin-invite-user/  notify/  truck-approve/  pretix-webhook/  pretix-sync/
│   ├── tests/database/              # pgTAP: 00_schema, 10_rls_*.test.sql, 20_publish.test.sql
│   ├── seed.sql                     # lokala testdata (aldrig riktiga personuppgifter eller PIN)
│   └── snippets/
├── scripts/                         # create-admin.mjs, import-*.mjs/.sql, provision-staff.mjs, gen-types.sh
├── legacy/                          # gamla migrationer, endast för referens
├── docs/ (runbooks: break-glass, restore, event-week-checklist)
├── ops/ (docker-compose, caddy, backup-skript, .env.example)
└── .github/workflows/ (ci.yml, deploy-staging.yml, deploy-prod.yml)
```
Regler: migrationer är **append-only** (nytt tidsstämplat filnamn; ändra aldrig en applicerad fil, i linje med `AGENTS.md`); en migration = en sammanhängande ändring; varje migration som skapar tabell innehåller RLS, grants, audit.attach och pgTAP-test i samma PR. Rollback = ny framåtmigration (inga down-filer), plus backup före produktionsmigration.

### 11.3 Lokal utvecklingsmiljö (Supabase CLI + Docker)

```bash
supabase init            # en gång
supabase start           # startar hela stacken lokalt (Postgres, GoTrue, PostgREST, Realtime, Storage, Studio, Mailpit)
supabase db reset        # kör alla migrationer + seed.sql på en tom DB (ska alltid fungera från noll)
supabase test db         # kör pgTAP-tester i supabase/tests/database
supabase db lint         # plpgsql_check/linter
supabase gen types typescript --local --schema pub,core,event,cms,staff,bar,sponsor,ticketing,truck > types/database.types.ts
supabase functions serve # edge functions lokalt med .env.local
```
- E-post lokalt fångas av Mailpit (ingen riktig e-post lämnar maskinen).
- `seed.sql`: ett event, platser, roller (redan i migration), 3 testpersoner med kända testlösenord/PIN **endast lokalt** (`seed.sql` körs aldrig mot staging/prod). Seed skapar användare via `auth.users`-insert med bcrypt-hash från `crypt(...)`, eller via ett `scripts/seed-local.mjs` med admin-API.
- Lokal miljö speglar produktionens `PGRST_DB_SCHEMAS` via `config.toml` (`[api] schemas`).

### 11.4 Test av RLS (pgTAP)
Varje policygrupp får ett test som *bevisar att fel användare nekas*. Mönster:

```sql
-- supabase/tests/database/10_rls_bar_requests.test.sql
begin;
select plan(6);

-- fixtur: event, plats, tre profiler
insert into auth.users (id, email, raw_app_meta_data) values
  ('00000000-0000-0000-0000-0000000000a1', 'staff@test.local', '{"kind":"staff"}'),
  ('00000000-0000-0000-0000-0000000000a2', 'wh@test.local',    '{"kind":"staff"}'),
  ('00000000-0000-0000-0000-0000000000a3', 'x@test.local',     '{"kind":"visitor"}');
insert into core.events (id, slug, year, name, starts_at, ends_at, is_current) values
  ('00000000-0000-0000-0000-0000000000e1', 'test-2027', 2027, 'Test', now(), now() + interval '2 days', true);
insert into core.locations (id, slug, name, kind) values ('00000000-0000-0000-0000-0000000000b1', 'bar-1', 'Bar 1', 'bar');
insert into core.role_assignments (profile_id, role_id)
  select '00000000-0000-0000-0000-0000000000a1', id from core.roles where key = 'bar_staff';
insert into core.role_assignments (profile_id, role_id)
  select '00000000-0000-0000-0000-0000000000a2', id from core.roles where key = 'warehouse';

-- agera som inloggad användare
create or replace function pg_temp.act_as(p_uid uuid, p_aal text default 'aal1') returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_uid, 'role', 'authenticated', 'aal', p_aal)::text, true);
  set local role authenticated;
end $$;

select pg_temp.act_as('00000000-0000-0000-0000-0000000000a1');
select lives_ok($$insert into bar.requests (location_id, request_type) values ('00000000-0000-0000-0000-0000000000b1','restock')$$,
  'barpersonal kan skapa förfrågan');
select is((select count(*)::int from bar.requests), 1, 'ser sin egen förfrågan');
select throws_ok($$update bar.requests set status = 'levererad'$$, '42501', null, 'barpersonal får inte ändra status');

reset role;
select pg_temp.act_as('00000000-0000-0000-0000-0000000000a3');
select is((select count(*)::int from bar.requests), 0, 'främmande användare ser inget');

reset role; set local role anon;
select throws_ok($$select * from bar.requests$$, '42501', null, 'anon nekas helt');
select throws_ok($$select * from core.persons$$, '42501', null, 'anon nekas på core');

select * from finish();
rollback;
```
Obligatoriska tester: (1) anon kan *inte* läsa något utanför `pub`, (2) admin-roller utan aal2 nekas, (3) `guard_publish` hindrar redaktör från att publicera, (4) `guard_role_assignment` hindrar eskalering, (5) displayrollen kan SELECT men inte INSERT/UPDATE, (6) audit-loggen kan inte ändras, (7) `pub.*`-vyer läcker inga utkast eller interna kolumner (jämför `information_schema.columns` mot en tillåtlista).

### 11.5 Validering av bilagan
Verktygen `psql` och Docker-daemon fanns inte tillgängliga när bilagan skrevs, så **bilagan är inte körd**; den har granskats manuellt för syntax (parenteser, `$$`-block, ordning på beroenden). Första uppgiften för en kodagent är att köra `supabase db reset` med bilagan som `20270101000000_core_foundation.sql` och åtgärda eventuella fel; förväntade punkter att titta på: `create trigger` på `auth.users` (kräver rätt ägare i den aktuella Supabase-imagen), `security definer`-funktioner med `set search_path = ''` (alla referenser är schemakvalificerade), enum-jämförelser mot literaler, `grant … (kolumnlista)`-syntax, och att `storage`-/`supabase_realtime`-blocken hoppas över/fungerar. Ren-Postgres-stub finns i bilagans slut (utkommenterad).

### 11.6 CI (GitHub Actions)

```yaml
name: ci
on: [pull_request]
jobs:
  db:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: supabase/setup-cli@v1
      - run: supabase start -x studio,imgproxy,vector     # lokal stack i CI
      - run: supabase db reset                            # migrationer + seed från noll
      - run: supabase test db                             # pgTAP
      - run: supabase db lint --fail-on error
      - run: ./scripts/check-rls.sh                       # se nedan
      - run: ./scripts/gen-types.sh && git diff --exit-code types/   # typer incheckade och aktuella
      - run: npx gitleaks detect --no-banner              # inga hemligheter i repo
```
`check-rls.sh` kör SQL mot lokala DB:n och misslyckas om: (a) tabell i exponerat schema saknar RLS (`pg_class.relrowsecurity = false`), (b) `anon` har rättigheter på något utanför `pub` (`information_schema.role_table_grants`), (c) någon `SECURITY DEFINER`-funktion saknar `search_path`-inställning, (d) någon policy innehåller literalen `using (true)` på annat än en uttryckligen allowlistad tabell (`core.locations`).

**Deploy:** staging automatiskt vid merge till `main` (`supabase db push --db-url "$STAGING_DB_URL"` via SSH-tunnel eller körare på servern; edge functions rsync:as till servern/edge-runtime-volymen), produktion manuellt (`workflow_dispatch` + godkännande) och **alltid efter** att en färsk backup tagits (11.7). Hemligheter ligger i GitHub Environments, aldrig i repo.

### 11.7 Self-hosted drift (kort)
- Docker Compose från Supabase officiella `docker/`-mapp, versioner **pinnade** (inga `latest`), uppgradering först i staging.
- Egen reverse proxy med TLS (Caddy/Nginx); öppna endast 443. Postgres (5432) och Studio (3000) bundna till localhost/VPN.
- JWT-hemlighet och nycklar genereras om (`utils/generate-keys.sh`); `ANON_KEY`/`SERVICE_ROLE_KEY` roteras vid misstanke; **den gamla nyckeln i barorders `.env`/historik anses röjd**.
- Övervakning: uptime-check (hemsida `pub`-endpoint + `auth/v1/health`), diskutrymme, Postgres-anslutningar, felrate i edge functions. Alert till Oscar (mail/push).

---

## 12. Backup, återställning och miljöer

**Miljöer**

| Miljö | Syfte | Data | Åtkomst |
|---|---|---|---|
| `local` | utveckling, CI | seed.sql | alla utvecklare/agenter |
| `staging` | integrationstest, import-repetition, preview av frontends | anonymiserad kopia av prod eller importerad legacy-data, aldrig riktiga PIN | utvecklare, Oscar |
| `prod` | drift | riktig data | operatör; migrationer endast via pipeline |

Staging = egen komposition (egen port/domän, egen JWT-nyckel, egen SMTP-sandbox) på samma server om resurserna räcker (kostnadsmässigt), annars separat liten VPS. Frontend-miljövariabler per miljö (`VITE_SUPABASE_URL/ANON_KEY`). Ingen delad nyckel mellan miljöerna.

**Backup (RPO 24 h normalt, 1 h under eventvecka; RTO ≤ 2 h)**
- Dagligen: `pg_dump -Fc` av hela DB:n (inkl. `auth`, `storage`-metadata) → komprimera → kryptera (`age`/`gpg`, nyckel offline) → kopiera **off-site** (annat datacenter/objektlagring). Under eventvecka: var 15:e minut WAL-arkivering (pgBackRest/wal-g) eller timdump. Retention: 7 dagliga, 4 veckovisa, 12 månatliga; plus en "frusen" backup direkt efter eventet.
- Storage-filer: `restic`/`rclone` av storage-volymen (dagligen, inkrementellt, krypterat). Metadata (storage.objects) följer med DB-dumpen; återställ båda ihop.
- Konfiguration (`.env`, compose, proxy-config) i versionshanterat krypterat valv (inte i vanligt repo).
- **Återställningstest**: kvartalsvis samt veckan före evenemanget: återställ senaste backup till staging, kör `supabase test db`-liknande smoke-test (`ops/restore-smoke.sql`: antal rader per tabell, en admin kan logga in, en `pub`-vy svarar). Inget som inte återställts testat räknas som backup.
- Före varje produktionsmigration: `pg_dump` + notera tidpunkt; migrationer körs i transaktion där möjligt.
- **Eventvecka-frysning**: inga schemamigrationer eller GoTrue-uppgraderingar från T-7 dagar till T+1 dag utan Oscars godkännande; endast datainnehåll ändras. Förberett "offline-läge"-papper (personalliggare på papper) ifall nätet faller.
- Radering/GDPR: personuppgifter i `core.persons` raderas/anonymiseras efter retentionstid; `audit.log` bevarar händelse utan namn (actor_id är uuid). Rättsligt kontrollera lagringstider (personalliggare, bokföringsunderlag via sponsoravtal).

---

## 13. Öppna frågor till beslutsfattare

1. Innehåller `staff_ledger_entries` verklig personalliggardata från ett genomfört event (ska i så fall bevaras/importeras), eller bara test?
2. Är `restock_requests`/`kitchen_orders` testdata (importeras inte) eller behövs historik/statistik?
3. Ska besökare/truckägare ha konto redan 2027 (fas 2) eller räcker Pretix + formulär?
4. Var körs servern (HostUp VPS?) och finns off-site-lagring för backup? Vem är operatör/andra nyckelhållare utöver Oscar?
5. Capacitor-apparna: ska iOS/Android byggas för 2027, eller räcker PWA? (Påverkar push-spåret och redirect-URI:er.)
6. Ska `staff`-användare logga in med PIN på *privata* telefoner också (då behövs strängare regler) eller bara på delade enheter?
7. Behöver sponsoravtal/fakturering finnas i systemet (då bör `private-docs`-bucket och avtalsmodell prioriteras och granskas ur bokförings-/GDPR-synpunkt)?

---

## 14. MVP vs senare, risker och prioriterad uppgiftslista

### 14.1 MVP och senare

| Fas | Innehåll | Resultat |
|---|---|---|
| **0 Grund** | Nytt backend-repo; Supabase lokalt; bilagan validerad och fixad; CI med pgTAP + `check-rls`; staging uppsatt | Grön `supabase db reset`, RLS-tester gröna |
| **1 Auth** | GoTrue-config, `create-admin`, bootstrap, MFA-flöde i appen; avstängd signup; **hemsidan: ta bort `VITE_ALLOW_ADMIN_SIGNUP` + `claim_first_admin` + `isAdmin`-fallback** | En super_admin kan logga in med TOTP; ingen kan registrera sig |
| **2 Publik läsyta** | `cms.*`, `sponsor.*`, `event.program_items/artists`, `pub`-vyer; importskript för sponsorer; hemsidan läser `pub` (anon) | Hemsidan visar publicerat innehåll från nya DB |
| **3 Admin i appen** | Appens adminvyer för sponsorer, nyheter, program, artister, FAQ, media; publicering + historik; audit-vy; användar-/rollhantering; enhetsregistrering | Hemsidans Bolt-admin kan tas bort |
| **4 Personal & bar** | `staff.*` (schema, personalliggare), `bar.*` (förfrågningar, kök); PIN-login + enheter; Realtime + push; import av barorder-masterdata; barorder byter från egen auth | Appen kör på nya DB:n; gamla PIN är borta |
| **5 Ticketing & truck** | Pretix edge functions, `ticketing.*`, `truck.*`, röstning, kartor, Mina sidor (besökarkonton) | Funktionsparitet med Prisma-visionen |
| **Senare** | Broadcast-realtime, tvåstegsgodkännande, partitionering av audit, lager/stock, budget/uppgifter med beroenden, SSO för funktionärer, anonymiserade staging-kopior automatiskt | |

### 14.2 Risker

| # | Risk | Sannolikhet/effekt | Åtgärd |
|---|---|---|---|
| 1 | RLS-hål (glömd policy, `using (true)`, saknad RLS på ny tabell) | Hög / Kritisk | `check-rls.sh` i CI, pgTAP per tabellgrupp, anon bara på `pub`, kodgranskning av policy-PR |
| 2 | Svag PIN (6 siffror) på delade enheter, axelsurfning | Medel / Medel | funktionärskod + PIN, låsning, device-bindning, minimal behörighet, kort session, rotation per event |
| 3 | Stulen/borttappad display eller surfplatta | Medel / Låg–Medel | enhetsspärr på sekunder, läs-endast-roll, ingen persondata i displayvyer |
| 4 | Admin låser ut sig (MFA tappad) | Medel / Hög | minst två admins, break-glass-runbook, koder sparade offline |
| 5 | Backup finns men går inte att återställa | Medel / Kritisk | schemalagda återställningstest, off-site, kryptering med testad nyckelhantering |
| 6 | Self-hosting: patchar, diskfull, cert-utgång | Medel / Hög | pinnade versioner, övervakning, uppgradera i staging först, eventvecka-frysning |
| 7 | Gammal anon-/service-nyckel och seed-PIN lever kvar | Hög / Hög | betrakta som röjda; ny JWT-hemlighet i nya stacken; gamla appen stängs av |
| 8 | Schema-drift mellan repon/typer | Medel / Medel | ett migrationsrepo, `gen:types` + diff i CI |
| 9 | Edge function-session-minting (generateLink + verifyOtp) ändras i framtida GoTrue | Låg–Medel / Hög | pinnad GoTrue-version, integrationstest i CI, fallback = server-signerad kortlivad JWT (dokumenterad avvägning) |
| 10 | Realtime-skalning/RLS-kostnad vid många klienter | Låg / Medel | < 200 samtidiga i MVP, Broadcast senare |
| 11 | Offline/dålig täckning på festivalplats | Medel / Hög (personalliggare) | pappersrutin, klient-kö för in/utstämpling (senare), lokal cache av schema |
| 12 | GDPR: personregister, PIN-utskrifter, loggar | Medel / Medel | persondata bara i `core.persons`, retention, krypterad CSV som raderas, åtkomst via roller + audit |
| 13 | Pris för generisk modell: för komplex för ett litet team | Medel / Medel | håll MVP litet (avsnitt 14.1), lägg rollmodellen på en yta, inte per-tabell-undantag |

### 14.3 Prioriterad uppgiftslista för kodagenter

Varje uppgift: egen branch, egen PR, grön CI. Ordningen är beroendeordning.

1. **Skapa backend-repo `aseda-platform`** med mappstruktur (11.2), `supabase init`, `config.toml` (api.schemas), CI-skelett, `.env.example`. *Klart när:* `supabase start` och tom `supabase db reset` fungerar lokalt.
2. **Validera och fixa bilagan** som `20270101000000_core_foundation.sql`: `supabase db reset`, åtgärda syntaxfel, lägg till `NOTIFY pgrst, 'reload schema'`. *Klart när:* hela filen körs rent två gånger i rad på ny DB (idempotenta delar) och `supabase db lint` är grön.
3. **pgTAP-svit för grunden**: tester enligt 11.4 (anon-nekas, MFA-krav, guard_publish, guard_role_assignment, display read-only, audit append-only). *Klart när:* `supabase test db` grön i CI.
4. **`scripts/check-rls.sh`** och koppla i CI (kontroller a–d i 11.6).
5. **Hårdgör hemsidan nu** (kan göras före backend-repot, i hemsidans repo): ta bort `VITE_ALLOW_ADMIN_SIGNUP` ur `.env.production`, ta bort `openAdminSignup`, `signUpFirstAdmin`, `claimFirstAdmin` ur `src/lib/auth.tsx` och sidor som anropar dem; ny migration som `drop policy` för `FOR ALL … USING (true)` på alla admin-tabeller och byter `votes`-insert; uppdatera `AGENTS.md`/`SECURITY.md`. *Klart när:* en nyregistrerad användare har noll skrivrättigheter (testad manuellt).
6. **Auth-edge functions**: `device-create/enroll/session`, `auth-pin-login`, `auth-pin-set`, `admin-invite-user`; DB-rollen `edge_auth` (migration); `scripts/create-admin.mjs`. Integrationstest mot lokal stack. *Klart när:* PIN-login ger session som uppfyller RLS-testerna och 6 felaktiga försök låser personen.
7. **Modulmigrationer `cms` och `sponsor`** (+ `pub`-vyer) enligt mönster B; pgTAP; `scripts/import-legacy-sponsors.mjs` körd mot lokal DB. *Klart när:* 62 sponsorer syns som utkast för admin och 0 syns för anon före publicering.
8. **`event`-modul** (program, artister, karta, qr) + `pub`-vyer; **hemsidan byter till `pub`-läsning** (en PR per sida, behåll gamla vägen bakom flagga tills klart).
9. **Appen: byt auth** (`src/lib/auth.ts` → Supabase Auth + PIN-flöde + enhetsläge; ta bort SHA-256-koden och `password_hash`/`pin`-fält), roll→permission-routing (`viewForRole` → permission-baserad), `supabase.ts` pekar mot nya URL:en. Ta bort demo-klientens beroende av `users.pin`.
10. **Appens admin för CMS/sponsorer** (ersätter hemsidans `/admin/*`), publicering, historik, audit-vy, användar-/rolladmin, enhetsregistrering. Därefter ta bort `/admin/*` ur hemsidan.
11. **`staff`- och `bar`-moduler** (migrationer, RLS-tester, Realtime-publikation, `notify`-function migrerad från `notify-request` med rollbaserad mottagarlogik, `core.push_endpoints`) + `scripts/import-barorder.sql` (staging-schema) körd mot staging. *Klart när:* köksdisplay (enhet) visar order i realtid och barpersonal (PIN) kan skicka förfrågan som lager får push för.
12. **Städa legacy**: bekräfta med kodsökning att Prisma-tabellerna i `truckmeet` inte används, arkivera gamla migrationer i `legacy/`, stäng av gamla barorder-Supabasen, rotera alla nycklar.
13. **Drift**: Docker Compose för prod/staging, proxy med rate limit, backupskript + off-site + restore-smoke, övervakning, runbooks (break-glass, restore, eventvecka). *Klart när:* en dokumenterad återställning från backup genomförts på staging.
14. **`ticketing`/`truck`-moduler**, Pretix edge functions (`pretix-webhook`, `pretix-sync`), röstnings-RPC, besökarkonton (3.10).
15. **Kontinuerligt**: uppdatera `AGENTS.md` i alla repon så att det pekar på backend-repot som enda migrationsägare och listar `has_permission`-konventionen ("auktorisering sker i RLS, aldrig i klienten").

### 14.4 Definition av klart för hela förslaget
- Ingen `anon`-grant utanför `pub`; ingen tabell utan RLS; ingen policy med `using (true)` utom allowlist.
- Ingen hemlighet i repo eller `VITE_*`; ingen PIN/lösenord i klartext eller osaltad hash någonstans.
- Första admin kan bara skapas av operatör; ingen signup i produktion.
- En fullständig återställning från backup är bevisad i staging.
- Hemsidan är ren läsyta mot `pub`; appen är enda admin.
