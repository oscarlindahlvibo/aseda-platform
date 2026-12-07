-- =============================================================================
-- 06-bilaga-grundschema.sql  --  UTKAST till första migrationen (gemensam databas)
-- Föreslaget filnamn i supabase/migrations/: 20270101000000_core_foundation.sql
--
-- STATUS: utkast. Inte körd mot någon databas när detta skrevs (varken psql eller
-- docker fanns tillgängligt). Ska valideras med `supabase db reset` (se förslag 06,
-- avsnitt 10) innan något annat byggs ovanpå.
--
-- Förutsätter Supabase (schemat `auth`, funktionerna auth.uid()/auth.jwt(), rollerna
-- anon/authenticated/service_role). För test i ren Postgres: kör först stubben i
-- slutet av filen (avsnitt Z, utkommenterad).
--
-- Innehåll:
--   0  Schemas, extensions, grants-grund
--   1  Hjälpfunktioner och enum-typer
--   2  core: events, profiles, persons, organizations, locations, files
--   3  core: roller, behörigheter, rolltilldelningar, has_permission()
--   4  core: enheter (kiosk/display) och PIN-uppgifter (private)
--   5  audit: loggtabell, revisioner, triggerfunktioner
--   6  Publiceringsmönster (guard_publish)
--   7  Exempeltabeller med RLS: cms, sponsor, staff, bar
--   8  pub: publika vyer för anon
--   9  Realtime, storage-policys, bootstrap av första admin
--  10  Seed: behörigheter och roller
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 0. Schemas, extensions
-- -----------------------------------------------------------------------------
create schema if not exists extensions;
create extension if not exists pgcrypto with schema extensions;

create schema if not exists core;       -- delade kärnentiteter + roller/behörighet
create schema if not exists event;      -- program, karta, planering (per event)
create schema if not exists cms;        -- publikt innehåll (nyheter, sidor, FAQ ...)
create schema if not exists staff;      -- schema, bemanning, personalliggare
create schema if not exists bar;        -- bar, lager, kök, förfrågningar
create schema if not exists sponsor;    -- sponsorer, nivåer, avtal, leveranser
create schema if not exists ticketing;  -- Pretix-spegling (read models), webhooks
create schema if not exists truck;      -- truckprofiler, röstning
create schema if not exists audit;      -- ändringslogg, revisioner
create schema if not exists pub;        -- ENDA schemat anon får läsa: publika vyer
create schema if not exists private;    -- aldrig exponerat via PostgREST: hemligheter, PIN, rate limit

comment on schema core is 'Delade kärnentiteter och rollmodell.';
comment on schema pub is 'Publika, skrivskyddade vyer för anon. Enda schemat anon har USAGE på.';
comment on schema private is 'Ej exponerat via API. Endast security definer-funktioner och service_role.';

-- Standard: inget är tillgängligt förrän det beviljas uttryckligen.
revoke all on schema core, event, cms, staff, bar, sponsor, ticketing, truck, audit, pub, private from public;

grant usage on schema core, event, cms, staff, bar, sponsor, ticketing, truck, audit to authenticated;
grant usage on schema pub to anon, authenticated;
-- policys anropar core.has_permission() med anroparens rättigheter:
grant usage on schema private to authenticated;
grant usage on schema core, event, cms, staff, bar, sponsor, ticketing, truck, audit, pub, private to service_role;

-- -----------------------------------------------------------------------------
-- 1. Typer och hjälpfunktioner
-- -----------------------------------------------------------------------------
do $$
begin
  if not exists (select 1 from pg_type t join pg_namespace n on n.oid = t.typnamespace
                 where n.nspname = 'core' and t.typname = 'publish_status') then
    create type core.publish_status as enum ('draft', 'published', 'archived');
  end if;
  if not exists (select 1 from pg_type t join pg_namespace n on n.oid = t.typnamespace
                 where n.nspname = 'core' and t.typname = 'event_stage') then
    create type core.event_stage as enum
      ('draft', 'announced', 'tickets_coming', 'tickets_on_sale', 'event_week', 'live', 'finished');
  end if;
  if not exists (select 1 from pg_type t join pg_namespace n on n.oid = t.typnamespace
                 where n.nspname = 'core' and t.typname = 'profile_kind') then
    -- admin = person med e-post + lösenord + MFA; staff = funktionär (ev. utan e-post, PIN);
    -- device = delad enhet (display/surfplatta); visitor = besökare/truckägare (senare).
    create type core.profile_kind as enum ('admin', 'staff', 'device', 'visitor');
  end if;
end
$$;

create or replace function core.set_updated_at()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.updated_at := now();
  return new;
end;
$$;

-- -----------------------------------------------------------------------------
-- 2. Kärnentiteter
-- -----------------------------------------------------------------------------

-- 2.1 Events (en rad per års-evenemang)
create table if not exists core.events (
  id                 uuid primary key default gen_random_uuid(),
  slug               text not null unique check (slug ~ '^[a-z0-9-]+$'),
  year               integer not null unique check (year between 2000 and 2100),
  name               text not null,
  stage              core.event_stage not null default 'draft',
  starts_at          timestamptz not null,
  ends_at            timestamptz not null,
  tickets_release_at timestamptz,
  is_current         boolean not null default false,
  settings           jsonb not null default '{}'::jsonb,
  created_at         timestamptz not null default now(),
  updated_at         timestamptz not null default now(),
  check (ends_at > starts_at)
);
-- högst ett "aktuellt" event
create unique index if not exists events_one_current on core.events (is_current) where is_current;
create trigger events_set_updated_at before update on core.events
  for each row execute function core.set_updated_at();

-- 2.2 Profiler: 1:1 med auth.users. Allt som styr behörighet bor här/i role_assignments,
--     aldrig i user_metadata (som användaren själv kan ändra).
create table if not exists core.profiles (
  id           uuid primary key references auth.users (id) on delete cascade,
  kind         core.profile_kind not null default 'visitor',
  display_name text not null default '',
  locale       text not null default 'sv',
  active       boolean not null default true,
  last_seen_at timestamptz,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now()
);
create trigger profiles_set_updated_at before update on core.profiles
  for each row execute function core.set_updated_at();

-- Skapa profil automatiskt när en auth-användare skapas. `kind` läses ENDAST från
-- raw_app_meta_data (kan bara sättas med service_role), aldrig från raw_user_meta_data.
create or replace function core.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_kind core.profile_kind;
begin
  v_kind := coalesce(nullif(new.raw_app_meta_data ->> 'kind', ''), 'visitor')::core.profile_kind;
  insert into core.profiles (id, kind, display_name)
  values (new.id, v_kind, coalesce(new.raw_app_meta_data ->> 'display_name', split_part(coalesce(new.email, ''), '@', 1)))
  on conflict (id) do nothing;
  return new;
end;
$$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function core.handle_new_user();

-- 2.3 Personer: alla människor vi behöver registrera (funktionärer, kontaktpersoner,
--     artister, förare). En person kan sakna inloggning (profile_id null).
create table if not exists core.persons (
  id              uuid primary key default gen_random_uuid(),
  profile_id      uuid unique references core.profiles (id) on delete set null,
  organization_id uuid,  -- FK läggs efter organizations nedan
  first_name      text not null,
  last_name       text not null default '',
  email           text,
  phone           text,
  note            text,
  active          boolean not null default true,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now()
);
create index if not exists persons_name_idx on core.persons (lower(last_name), lower(first_name));
create trigger persons_set_updated_at before update on core.persons
  for each row execute function core.set_updated_at();

-- 2.4 Organisationer: sponsorer, utställare, leverantörer, myndigheter, föreningar
create table if not exists core.organizations (
  id         uuid primary key default gen_random_uuid(),
  slug       text not null unique check (slug ~ '^[a-z0-9-]+$'),
  name       text not null,
  org_number text,
  kinds      text[] not null default array[]::text[],  -- t.ex. {sponsor,exhibitor,supplier}
  website    text,
  email      text,
  phone      text,
  note       text,
  active     boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create trigger organizations_set_updated_at before update on core.organizations
  for each row execute function core.set_updated_at();

alter table core.persons
  drop constraint if exists persons_organization_id_fkey,
  add constraint persons_organization_id_fkey
    foreign key (organization_id) references core.organizations (id) on delete set null;

-- 2.5 Platser (barer, scener, kök, lager, entréer ...). event_id null = återanvändbar plats.
create table if not exists core.locations (
  id         uuid primary key default gen_random_uuid(),
  event_id   uuid references core.events (id) on delete cascade,
  parent_id  uuid references core.locations (id) on delete set null,
  slug       text not null check (slug ~ '^[a-z0-9-]+$'),
  name       text not null,
  kind       text not null default 'area'
             check (kind in ('area', 'bar', 'kitchen', 'warehouse', 'stage', 'gate', 'camp', 'office', 'other')),
  sort_order integer not null default 0,
  active     boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create unique index if not exists locations_event_slug on core.locations (coalesce(event_id, '00000000-0000-0000-0000-000000000000'::uuid), slug);
create trigger locations_set_updated_at before update on core.locations
  for each row execute function core.set_updated_at();

-- 2.6 Filer/media: metadata om objekt i Supabase Storage
create table if not exists core.files (
  id         uuid primary key default gen_random_uuid(),
  event_id   uuid references core.events (id) on delete set null,
  bucket     text not null,
  path       text not null,
  mime_type  text not null,
  size_bytes bigint not null check (size_bytes >= 0),
  width      integer,
  height     integer,
  alt        text,
  credit     text,
  created_by uuid references core.profiles (id) on delete set null,
  created_at timestamptz not null default now(),
  unique (bucket, path)
);

-- -----------------------------------------------------------------------------
-- 3. Roller, behörigheter, tilldelningar
-- -----------------------------------------------------------------------------
create table if not exists core.permissions (
  key         text primary key check (key = '*' or key ~ '^[a-z_]+(\.[a-z_]+)+$'),
  description text not null default ''
);

create table if not exists core.roles (
  id           uuid primary key default gen_random_uuid(),
  key          text not null unique check (key ~ '^[a-z_]+$'),
  name         text not null,
  description  text not null default '',
  requires_mfa boolean not null default false,  -- kräver aal2 i JWT
  is_system    boolean not null default false,  -- seedad roll, får inte raderas
  created_at   timestamptz not null default now()
);

create table if not exists core.role_permissions (
  role_id        uuid not null references core.roles (id) on delete cascade,
  permission_key text not null references core.permissions (key) on delete cascade,
  primary key (role_id, permission_key)
);

create table if not exists core.role_assignments (
  id          uuid primary key default gen_random_uuid(),
  profile_id  uuid not null references core.profiles (id) on delete cascade,
  role_id     uuid not null references core.roles (id) on delete restrict,
  event_id    uuid references core.events (id) on delete cascade,  -- null = gäller alla event
  valid_from  timestamptz not null default now(),
  valid_to    timestamptz,
  granted_by  uuid references core.profiles (id) on delete set null,
  revoked_at  timestamptz,
  created_at  timestamptz not null default now(),
  check (valid_to is null or valid_to > valid_from)
);
create unique index if not exists role_assignments_unique_active
  on core.role_assignments (profile_id, role_id, coalesce(event_id, '00000000-0000-0000-0000-000000000000'::uuid))
  where revoked_at is null;
create index if not exists role_assignments_profile_idx on core.role_assignments (profile_id) where revoked_at is null;

-- Kärnan i behörighetssystemet. security definer så att funktionen kan läsa
-- tilldelningarna oavsett RLS (annars rekursion). Läser bara anroparens egna rader.
-- p_event_id null  => endast globala tilldelningar (event_id is null) räknas.
-- p_event_id satt  => globala OCH tilldelningar för just det eventet räknas.
create or replace function core.has_permission(p_permission text, p_event_id uuid default null)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from core.role_assignments ra
    join core.profiles p        on p.id = ra.profile_id and p.active
    join core.roles r           on r.id = ra.role_id
    join core.role_permissions rp on rp.role_id = r.id
    where ra.profile_id = (select auth.uid())
      and ra.revoked_at is null
      and ra.valid_from <= now()
      and (ra.valid_to is null or ra.valid_to > now())
      and (ra.event_id is null or ra.event_id = p_event_id)
      and (rp.permission_key = p_permission or rp.permission_key = '*')
      and (not r.requires_mfa or coalesce((select auth.jwt()) ->> 'aal', 'aal1') = 'aal2')
  );
$$;

comment on function core.has_permission(text, uuid) is
  'Sant om inloggad användare har permission (ev. i ett visst event). Roller med requires_mfa kräver aal2.';

-- UI-hjälp: lista över anroparens egna permissions (endast för att visa/dölja menyer, inte säkerhet).
create or replace function core.my_permissions(p_event_id uuid default null)
returns text[]
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(array_agg(distinct rp.permission_key), array[]::text[])
  from core.role_assignments ra
  join core.profiles p on p.id = ra.profile_id and p.active
  join core.roles r on r.id = ra.role_id
  join core.role_permissions rp on rp.role_id = r.id
  where ra.profile_id = (select auth.uid())
    and ra.revoked_at is null
    and ra.valid_from <= now()
    and (ra.valid_to is null or ra.valid_to > now())
    and (ra.event_id is null or ra.event_id = p_event_id)
    and (not r.requires_mfa or coalesce((select auth.jwt()) ->> 'aal', 'aal1') = 'aal2');
$$;
revoke all on function core.my_permissions(uuid) from public, anon;
grant execute on function core.my_permissions(uuid) to authenticated, service_role;

-- Hjälpare: det aktuella eventets id (för defaultvärden i event-bundna tabeller)
create or replace function core.current_event_id()
returns uuid
language sql
stable
security definer
set search_path = ''
as $$
  select id from core.events where is_current limit 1;
$$;

revoke all on function core.has_permission(text, uuid) from public, anon;
grant execute on function core.has_permission(text, uuid) to authenticated, service_role;
revoke all on function core.current_event_id() from public, anon;
grant execute on function core.current_event_id() to authenticated, service_role;

-- Skydd mot privilegieeskalering: bara den som själv har '*' får dela ut roller
-- som innehåller '*' eller roles.manage, och MFA-roller får bara ges till kind = 'admin'.
create or replace function core.guard_role_assignment()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_requires_mfa boolean;
  v_powerful boolean;
  v_kind core.profile_kind;
begin
  select r.requires_mfa,
         exists (select 1 from core.role_permissions rp
                 where rp.role_id = r.id and rp.permission_key in ('*', 'roles.manage'))
    into v_requires_mfa, v_powerful
  from core.roles r where r.id = new.role_id;

  select kind into v_kind from core.profiles where id = new.profile_id;

  if v_requires_mfa and v_kind is distinct from 'admin' then
    raise exception 'Rollen kräver MFA och kan bara ges till profiler av typen admin';
  end if;

  -- auth.uid() är null för service_role/migrationer (bootstrap, import) och släpps igenom.
  if v_powerful and (select auth.uid()) is not null and not core.has_permission('*') then
    raise exception 'Endast super_admin får tilldela denna roll';
  end if;

  if tg_op = 'INSERT' and new.granted_by is null then
    new.granted_by := (select auth.uid());
  end if;
  return new;
end;
$$;

create trigger role_assignments_guard
  before insert or update on core.role_assignments
  for each row execute function core.guard_role_assignment();

-- -----------------------------------------------------------------------------
-- 4. Enheter (kiosk/display) och PIN-uppgifter
-- -----------------------------------------------------------------------------
create table if not exists core.devices (
  id                     uuid primary key default gen_random_uuid(),
  profile_id             uuid unique references core.profiles (id) on delete set null,  -- "skuggkonto" i auth
  name                   text not null,
  kind                   text not null check (kind in
                           ('kitchen_display', 'bar_display', 'schedule_display', 'exhibition_display', 'staff_tablet')),
  event_id               uuid references core.events (id) on delete set null,
  location_id            uuid references core.locations (id) on delete set null,
  secret_hash            text,          -- sha-256 av enhetens hemlighet; läses aldrig av klienter
  enrollment_code_hash   text,          -- engångskod (QR), hashad
  enrollment_expires_at  timestamptz,
  enrolled_at            timestamptz,
  last_seen_at           timestamptz,
  revoked_at             timestamptz,
  created_by             uuid references core.profiles (id) on delete set null,
  created_at             timestamptz not null default now()
);

-- PIN-uppgifter för funktionärer. Aldrig exponerat. Hash = bcrypt av HMAC(pepper, pin)
-- (peppern ligger som secret i edge function, inte i databasen).
create table if not exists private.pin_credentials (
  person_id    uuid primary key references core.persons (id) on delete cascade,
  login_code   text unique check (login_code is null or login_code ~ '^[A-Z0-9]{6}$'),  -- tryckt på namnbricka; PIN gäller bara tillsammans med koden
  pin_hash     text not null,
  failed_count integer not null default 0,
  locked_until timestamptz,
  last_ok_at   timestamptz,
  rotated_at   timestamptz not null default now()
);

-- Rate limit-underlag för edge functions (service_role). Rensas av pg_cron.
create table if not exists private.auth_attempts (
  id       bigint generated always as identity primary key,
  logged_at timestamptz not null default now(),
  kind     text not null,            -- 'pin', 'device', 'magiclink'
  subject  text not null,            -- person_id / device_id / e-post (hashad)
  ip       inet,
  success  boolean not null
);
create index if not exists auth_attempts_lookup on private.auth_attempts (kind, subject, logged_at desc);
create index if not exists auth_attempts_ip on private.auth_attempts (ip, logged_at desc);

create or replace function private.set_pin(p_person_id uuid, p_pin_peppered text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  -- Edge function skickar HMAC-hex (64 tecken) av PIN:en; råa PIN-regler valideras där.
  if p_pin_peppered !~ '^[0-9a-f]{64}$' then
    raise exception 'Ogiltigt PIN-format';
  end if;
  insert into private.pin_credentials (person_id, pin_hash)
  values (p_person_id, extensions.crypt(p_pin_peppered, extensions.gen_salt('bf', 10)))
  on conflict (person_id) do update
    set pin_hash = excluded.pin_hash, failed_count = 0, locked_until = null, rotated_at = now();
end;
$$;

-- Verifierar PIN med låsning: 5 felförsök => 15 min spärr. Returnerar bara sant/falskt.
create or replace function private.verify_pin(p_person_id uuid, p_pin_peppered text)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_row private.pin_credentials%rowtype;
  v_ok  boolean;
begin
  select * into v_row from private.pin_credentials where person_id = p_person_id for update;
  if not found then
    perform extensions.crypt(p_pin_peppered, extensions.gen_salt('bf', 10));  -- jämna ut tidsåtgång
    return false;
  end if;
  if v_row.locked_until is not null and v_row.locked_until > now() then
    return false;
  end if;

  v_ok := v_row.pin_hash = extensions.crypt(p_pin_peppered, v_row.pin_hash);

  if v_ok then
    update private.pin_credentials
       set failed_count = 0, locked_until = null, last_ok_at = now()
     where person_id = p_person_id;
  else
    update private.pin_credentials
       set failed_count = failed_count + 1,
           locked_until = case when failed_count + 1 >= 5 then now() + interval '15 minutes' else null end
     where person_id = p_person_id;
  end if;
  return v_ok;
end;
$$;

-- Dessa får aldrig anropas av klienter:
revoke all on function private.set_pin(uuid, text) from public, anon, authenticated;
revoke all on function private.verify_pin(uuid, text) from public, anon, authenticated;
grant execute on function private.set_pin(uuid, text) to service_role;
grant execute on function private.verify_pin(uuid, text) to service_role;
revoke all on private.pin_credentials, private.auth_attempts from public, anon, authenticated;
grant select, insert, update, delete on private.pin_credentials, private.auth_attempts to service_role;

-- Bootstrap av första admin. Körs ENDAST av operatören (service_role/psql), aldrig av klient.
create or replace function private.bootstrap_first_admin(p_user_id uuid)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role uuid;
begin
  perform pg_advisory_xact_lock(hashtextextended('core:first-admin', 0));

  select id into v_role from core.roles where key = 'super_admin';
  if v_role is null then
    raise exception 'Rollen super_admin saknas (seed har inte körts)';
  end if;

  if exists (select 1 from core.role_assignments ra
             where ra.role_id = v_role and ra.revoked_at is null) then
    return false;  -- det finns redan en super_admin
  end if;

  insert into core.profiles (id, kind) values (p_user_id, 'admin')
  on conflict (id) do update set kind = 'admin', active = true;

  insert into core.role_assignments (profile_id, role_id) values (p_user_id, v_role);
  return true;
end;
$$;
revoke all on function private.bootstrap_first_admin(uuid) from public, anon, authenticated;
grant execute on function private.bootstrap_first_admin(uuid) to service_role;

-- -----------------------------------------------------------------------------
-- 5. Audit: ändringslogg + revisioner
-- -----------------------------------------------------------------------------
create table if not exists audit.log (
  id           bigint generated always as identity primary key,
  logged_at    timestamptz not null default now(),
  actor_id     uuid,                    -- ingen FK: loggen ska överleva borttagna konton
  actor_kind   text not null default 'user',   -- 'user' | 'system'
  action       text not null check (action in ('insert', 'update', 'delete')),
  schema_name  text not null,
  table_name   text not null,
  row_id       text,
  event_id     uuid,
  changed_keys text[],
  old_data     jsonb,
  new_data     jsonb,
  client_ip    text
);
create index if not exists audit_log_row on audit.log (schema_name, table_name, row_id, logged_at desc);
create index if not exists audit_log_actor on audit.log (actor_id, logged_at desc);
create index if not exists audit_log_event on audit.log (event_id, logged_at desc);

create table if not exists audit.revisions (
  id         bigint generated always as identity primary key,
  schema_name text not null,
  table_name  text not null,
  row_id      text not null,
  version     integer not null,
  data        jsonb not null,
  author_id   uuid,
  created_at  timestamptz not null default now(),
  unique (schema_name, table_name, row_id, version)
);

-- Loggen är append-only, även för superanvändare via API:t.
create or replace function audit.deny_mutation()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  raise exception 'audit.% är append-only', tg_table_name;
end;
$$;
create trigger audit_log_immutable before update or delete on audit.log
  for each row execute function audit.deny_mutation();
create trigger audit_log_no_truncate before truncate on audit.log
  for each statement execute function audit.deny_mutation();
create trigger audit_revisions_immutable before update or delete on audit.revisions
  for each row execute function audit.deny_mutation();

-- Generisk triggerfunktion. Argument = kolumner som aldrig ska loggas (t.ex. secret_hash).
create or replace function audit.log_change()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_old     jsonb;
  v_new     jsonb;
  v_actor   uuid;
  v_changed text[];
  v_headers jsonb;
begin
  if tg_op in ('UPDATE', 'DELETE') then v_old := to_jsonb(old) - tg_argv; end if;
  if tg_op in ('INSERT', 'UPDATE') then v_new := to_jsonb(new) - tg_argv; end if;

  if tg_op = 'UPDATE' then
    -- ignorera rena updated_at-ändringar
    if (v_old - 'updated_at') = (v_new - 'updated_at') then
      return null;
    end if;
    select array_agg(k) into v_changed
    from jsonb_object_keys(v_new) as k
    where k <> 'updated_at' and (v_old -> k) is distinct from (v_new -> k);
  end if;

  v_actor := coalesce((select auth.uid()), nullif(current_setting('app.actor_id', true), '')::uuid);
  begin
    v_headers := nullif(current_setting('request.headers', true), '')::jsonb;
  exception when others then
    v_headers := null;
  end;

  insert into audit.log (actor_id, actor_kind, action, schema_name, table_name, row_id, event_id,
                         changed_keys, old_data, new_data, client_ip)
  values (v_actor,
          case when v_actor is null then 'system' else 'user' end,
          lower(tg_op), tg_table_schema, tg_table_name,
          coalesce(v_new ->> 'id', v_old ->> 'id'),
          nullif(coalesce(v_new ->> 'event_id', v_old ->> 'event_id'), '')::uuid,
          v_changed, v_old, v_new,
          split_part(coalesce(v_headers ->> 'x-forwarded-for', ''), ',', 1));
  return null;
end;
$$;

-- Revisionssnapshot (full rad) för publicerbart innehåll: stöder historik och återställning.
create or replace function audit.record_revision()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_row_id text := to_jsonb(new) ->> 'id';
  v_next   integer;
begin
  perform pg_advisory_xact_lock(hashtextextended(tg_table_schema || '.' || tg_table_name || ':' || v_row_id, 0));
  select coalesce(max(version), 0) + 1 into v_next
  from audit.revisions
  where schema_name = tg_table_schema and table_name = tg_table_name and row_id = v_row_id;

  insert into audit.revisions (schema_name, table_name, row_id, version, data, author_id)
  values (tg_table_schema, tg_table_name, v_row_id, v_next, to_jsonb(new), (select auth.uid()));
  return null;
end;
$$;

-- Hjälpare: koppla audit-trigger på en tabell. Anrop: select audit.attach('cms.news_articles');
create or replace function audit.attach(p_table regclass, p_skip_columns text[] default '{}', p_revisions boolean default false)
returns void
language plpgsql
as $$
declare
  v_args text := '';
begin
  if array_length(p_skip_columns, 1) is not null then
    select string_agg(quote_literal(c), ', ') into v_args from unnest(p_skip_columns) as c;
  end if;

  execute format('drop trigger if exists zz_audit_log on %s', p_table);
  execute format(
    'create trigger zz_audit_log after insert or update or delete on %s for each row execute function audit.log_change(%s)',
    p_table, coalesce(v_args, ''));

  if p_revisions then
    execute format('drop trigger if exists zz_audit_revision on %s', p_table);
    execute format(
      'create trigger zz_audit_revision after insert or update on %s for each row execute function audit.record_revision()',
      p_table);
  end if;
end;
$$;

alter table audit.log enable row level security;
alter table audit.revisions enable row level security;

create policy audit_log_read on audit.log for select to authenticated
  using ((select core.has_permission('audit.read', event_id)));
create policy audit_revisions_read on audit.revisions for select to authenticated
  using ((select core.has_permission('audit.read')) or (select core.has_permission('cms.read')));

revoke all on audit.log, audit.revisions from public, anon, authenticated;
grant select on audit.log, audit.revisions to authenticated;
grant select, insert on audit.log, audit.revisions to service_role;

-- -----------------------------------------------------------------------------
-- 6. Publiceringsmönster
-- Konvention för publicerbara tabeller: kolumnerna status core.publish_status,
-- published_at timestamptz och (valfritt) publish_at timestamptz samt event_id.
-- Redaktörer (…write) får skriva utkast; bara den med publiceringsbehörighet får
-- ändra status till eller från 'published'. service_role (auth.uid() null) släpps igenom.
-- -----------------------------------------------------------------------------
create or replace function core.guard_publish()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_perm  text := tg_argv[0];
  v_event uuid := nullif(to_jsonb(new) ->> 'event_id', '')::uuid;
  v_old_status core.publish_status;
  v_new_status core.publish_status := (to_jsonb(new) ->> 'status')::core.publish_status;
begin
  if tg_op = 'UPDATE' then
    v_old_status := (to_jsonb(old) ->> 'status')::core.publish_status;
  end if;

  if (select auth.uid()) is not null
     and (v_new_status = 'published' or v_old_status = 'published')
     and v_new_status is distinct from v_old_status
     and not core.has_permission(v_perm, v_event) then
    raise exception 'Saknar behörighet (%) för att publicera eller avpublicera', v_perm
      using errcode = '42501';
  end if;

  if v_new_status = 'published' and (tg_op = 'INSERT' or v_old_status is distinct from 'published') then
    new.published_at := coalesce(new.published_at, now());
  end if;
  return new;
end;
$$;

-- -----------------------------------------------------------------------------
-- 7. Exempeltabeller med RLS
-- -----------------------------------------------------------------------------

-- 7.1 cms.news_articles  (publicerbart innehåll, anon läser via pub.news)
create table if not exists cms.news_articles (
  id          uuid primary key default gen_random_uuid(),
  event_id    uuid references core.events (id) on delete cascade,  -- null = global nyhet
  slug        text not null,
  title       text not null,
  excerpt     text not null default '',
  body        jsonb not null default '{}'::jsonb,
  image_id    uuid references core.files (id) on delete set null,
  status      core.publish_status not null default 'draft',
  publish_at  timestamptz,
  published_at timestamptz,
  created_by  uuid references core.profiles (id) on delete set null default auth.uid(),
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);
create unique index if not exists news_event_slug on cms.news_articles (coalesce(event_id, '00000000-0000-0000-0000-000000000000'::uuid), slug);
create index if not exists news_status_idx on cms.news_articles (status, published_at desc);

create trigger news_set_updated_at before update on cms.news_articles
  for each row execute function core.set_updated_at();
create trigger news_guard_publish before insert or update on cms.news_articles
  for each row execute function core.guard_publish('cms.publish');

alter table cms.news_articles enable row level security;
create policy news_select on cms.news_articles for select to authenticated
  using ((select core.has_permission('cms.read', event_id)));
create policy news_insert on cms.news_articles for insert to authenticated
  with check ((select core.has_permission('cms.write', event_id)));
create policy news_update on cms.news_articles for update to authenticated
  using ((select core.has_permission('cms.write', event_id)))
  with check ((select core.has_permission('cms.write', event_id)));
create policy news_delete on cms.news_articles for delete to authenticated
  using ((select core.has_permission('cms.publish', event_id)));
revoke all on cms.news_articles from public, anon, authenticated;
grant select, insert, update, delete on cms.news_articles to authenticated;

-- 7.2 sponsor.tiers + sponsor.sponsorships (organisation x event x nivå)
create table if not exists sponsor.tiers (
  id         uuid primary key default gen_random_uuid(),
  event_id   uuid not null references core.events (id) on delete cascade,
  slug       text not null check (slug ~ '^[a-z0-9-]+$'),
  name       text not null,
  rank       integer not null,                 -- lägre = högre upp (huvudpartner = 10)
  is_public  boolean not null default true,
  unique (event_id, slug)
);

create table if not exists sponsor.sponsorships (
  id              uuid primary key default gen_random_uuid(),
  event_id        uuid not null references core.events (id) on delete cascade,
  organization_id uuid not null references core.organizations (id) on delete restrict,
  tier_id         uuid references sponsor.tiers (id) on delete set null,
  description     text not null default '',
  logo_id         uuid references core.files (id) on delete set null,
  sort_order      integer not null default 100,
  status          core.publish_status not null default 'draft',
  published_at    timestamptz,
  internal_note   text,                        -- aldrig i publik vy
  contact_person_id uuid references core.persons (id) on delete set null,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now(),
  unique (event_id, organization_id)
);
create trigger sponsorships_set_updated_at before update on sponsor.sponsorships
  for each row execute function core.set_updated_at();
create trigger sponsorships_guard_publish before insert or update on sponsor.sponsorships
  for each row execute function core.guard_publish('sponsor.publish');

alter table sponsor.tiers enable row level security;
alter table sponsor.sponsorships enable row level security;

create policy tiers_select on sponsor.tiers for select to authenticated
  using ((select core.has_permission('sponsor.read', event_id)));
create policy tiers_write on sponsor.tiers for all to authenticated
  using ((select core.has_permission('sponsor.write', event_id)))
  with check ((select core.has_permission('sponsor.write', event_id)));

create policy sponsorships_select on sponsor.sponsorships for select to authenticated
  using ((select core.has_permission('sponsor.read', event_id)));
create policy sponsorships_write on sponsor.sponsorships for all to authenticated
  using ((select core.has_permission('sponsor.write', event_id)))
  with check ((select core.has_permission('sponsor.write', event_id)));

revoke all on sponsor.tiers, sponsor.sponsorships from public, anon, authenticated;
grant select, insert, update, delete on sponsor.tiers, sponsor.sponsorships to authenticated;

-- 7.3 staff.ledger_entries  (personalliggare: append-mest, ingen radering)
create table if not exists staff.ledger_entries (
  id            uuid primary key default gen_random_uuid(),
  event_id      uuid not null default core.current_event_id() references core.events (id) on delete restrict,
  person_id     uuid not null references core.persons (id) on delete restrict,
  location_id   uuid references core.locations (id) on delete set null,
  position_name text,
  check_in_at   timestamptz not null default now(),
  check_out_at  timestamptz,
  source        text not null default 'self' check (source in ('self', 'operator')),
  device_id     uuid references core.devices (id) on delete set null,
  recorded_by   uuid references core.profiles (id) on delete set null default auth.uid(),
  note          text,
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now(),
  check (check_out_at is null or check_out_at >= check_in_at)
);
create index if not exists ledger_event_person on staff.ledger_entries (event_id, person_id, check_in_at desc);
create trigger ledger_set_updated_at before update on staff.ledger_entries
  for each row execute function core.set_updated_at();

alter table staff.ledger_entries enable row level security;

-- Läsa: personalliggaransvarig/admin, eller sina egna rader.
create policy ledger_select on staff.ledger_entries for select to authenticated
  using (
    (select core.has_permission('staff.ledger.read', event_id))
    or person_id in (select p.id from core.persons p where p.profile_id = (select auth.uid()))
  );
-- Stämpla in: operatör (för andra) eller sig själv.
create policy ledger_insert on staff.ledger_entries for insert to authenticated
  with check (
    (select core.has_permission('staff.ledger.write', event_id))
    or (
      (select core.has_permission('staff.ledger.checkin', event_id))
      and source = 'self'
      and check_out_at is null
      and check_in_at > now() - interval '10 minutes'   -- ingen efterhandsregistrering på egen hand
      and person_id in (select p.id from core.persons p where p.profile_id = (select auth.uid()))
    )
  );
-- Stämpla ut: samma regler. Kolumnrättigheter nedan begränsar vad som får ändras.
create policy ledger_update on staff.ledger_entries for update to authenticated
  using (
    (select core.has_permission('staff.ledger.write', event_id))
    or person_id in (select p.id from core.persons p where p.profile_id = (select auth.uid()))
  )
  with check (
    (select core.has_permission('staff.ledger.write', event_id))
    or person_id in (select p.id from core.persons p where p.profile_id = (select auth.uid()))
  );
-- Ingen delete-policy och inget DELETE-grant: rättelser görs genom ny rad/notering.
revoke all on staff.ledger_entries from public, anon, authenticated;
grant select on staff.ledger_entries to authenticated;
grant insert (event_id, person_id, location_id, position_name, check_in_at, check_out_at, source, device_id, note)
  on staff.ledger_entries to authenticated;   -- recorded_by/created_at sätts alltid av databasen
grant update (check_out_at, note) on staff.ledger_entries to authenticated;

-- 7.4 bar.requests + bar.request_items (påfyllning, tombackar, avfall, staff-anrop)
create table if not exists bar.requests (
  id           uuid primary key default gen_random_uuid(),
  event_id     uuid not null default core.current_event_id() references core.events (id) on delete restrict,
  location_id  uuid not null references core.locations (id) on delete restrict,
  request_type text not null default 'restock'
               check (request_type in ('restock', 'crate_pickup', 'waste_pickup', 'security_call', 'it_support', 'serving_manager')),
  priority     text not null default 'inom_20' check (priority in ('akut', 'inom_20', 'senare')),
  status       text not null default 'mottagen' check (status in ('mottagen', 'pa_vag', 'levererad', 'avbruten')),
  note         text,
  created_by   uuid not null default auth.uid() references core.profiles (id) on delete restrict,
  handled_by   uuid references core.profiles (id) on delete set null,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now()
);
create index if not exists bar_requests_open on bar.requests (event_id, status, created_at desc);
create trigger bar_requests_set_updated_at before update on bar.requests
  for each row execute function core.set_updated_at();

create table if not exists bar.request_items (
  id         uuid primary key default gen_random_uuid(),
  request_id uuid not null references bar.requests (id) on delete cascade,
  product_id uuid,           -- FK mot bar.products läggs i nästa migration
  quantity   integer not null default 1 check (quantity > 0),
  created_at timestamptz not null default now()
);

alter table bar.requests enable row level security;
alter table bar.request_items enable row level security;

create policy requests_select on bar.requests for select to authenticated
  using ((select core.has_permission('bar.request.read', event_id)) or created_by = (select auth.uid()));
create policy requests_insert on bar.requests for insert to authenticated
  with check ((select core.has_permission('bar.request.create', event_id)) and created_by = (select auth.uid()));
create policy requests_update on bar.requests for update to authenticated
  using ((select core.has_permission('bar.request.fulfil', event_id)))
  with check ((select core.has_permission('bar.request.fulfil', event_id)));

create policy request_items_select on bar.request_items for select to authenticated
  using (exists (select 1 from bar.requests r where r.id = request_id));  -- ärver requests_select via RLS
create policy request_items_insert on bar.request_items for insert to authenticated
  with check (exists (select 1 from bar.requests r
                      where r.id = request_id and r.created_by = (select auth.uid())));

revoke all on bar.requests, bar.request_items from public, anon, authenticated;
grant select on bar.requests to authenticated;
grant insert (event_id, location_id, request_type, priority, note) on bar.requests to authenticated;
grant select, insert on bar.request_items to authenticated;
grant update (status, handled_by) on bar.requests to authenticated;

-- 7.5 bar.kitchen_orders  (köksskärm: displayen får bara LÄSA)
create table if not exists bar.kitchen_orders (
  id           uuid primary key default gen_random_uuid(),
  event_id     uuid not null default core.current_event_id() references core.events (id) on delete restrict,
  order_number text not null,
  status       text not null default 'ready' check (status in ('preparing', 'ready', 'collected')),
  created_by   uuid references core.profiles (id) on delete set null default auth.uid(),
  dismissed_at timestamptz,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now()
);
create index if not exists kitchen_orders_active on bar.kitchen_orders (event_id, created_at) where dismissed_at is null;
create trigger kitchen_orders_set_updated_at before update on bar.kitchen_orders
  for each row execute function core.set_updated_at();

alter table bar.kitchen_orders enable row level security;
create policy kitchen_orders_select on bar.kitchen_orders for select to authenticated
  using ((select core.has_permission('bar.kitchen.read', event_id))
         or (select core.has_permission('display.kitchen', event_id)));
create policy kitchen_orders_write on bar.kitchen_orders for all to authenticated
  using ((select core.has_permission('bar.kitchen.write', event_id)))
  with check ((select core.has_permission('bar.kitchen.write', event_id)));
revoke all on bar.kitchen_orders from public, anon, authenticated;
grant select, insert, update, delete on bar.kitchen_orders to authenticated;

-- 7.6 Kärntabellernas RLS
alter table core.events enable row level security;
alter table core.profiles enable row level security;
alter table core.persons enable row level security;
alter table core.organizations enable row level security;
alter table core.locations enable row level security;
alter table core.files enable row level security;
alter table core.permissions enable row level security;
alter table core.roles enable row level security;
alter table core.role_permissions enable row level security;
alter table core.role_assignments enable row level security;
alter table core.devices enable row level security;

-- events: alla inloggade ser icke-utkast; admin ser allt och skriver
create policy events_select on core.events for select to authenticated
  using (stage <> 'draft' or (select core.has_permission('event.manage', id)));
create policy events_write on core.events for all to authenticated
  using ((select core.has_permission('event.manage', id)))
  with check ((select core.has_permission('event.manage', id)));

-- profiles: se egen profil, eller alla om users.read; ändra bara eget visningsnamn/språk
create policy profiles_select on core.profiles for select to authenticated
  using (id = (select auth.uid()) or (select core.has_permission('users.read')));
create policy profiles_update_own on core.profiles for update to authenticated
  using (id = (select auth.uid())) with check (id = (select auth.uid()));
create policy profiles_update_admin on core.profiles for update to authenticated
  using ((select core.has_permission('users.manage')))
  with check ((select core.has_permission('users.manage')));

-- persons (innehåller personuppgifter, GDPR): egen rad, eller people.read/people.write
create policy persons_select on core.persons for select to authenticated
  using (profile_id = (select auth.uid()) or (select core.has_permission('people.read')));
create policy persons_write on core.persons for all to authenticated
  using ((select core.has_permission('people.write')))
  with check ((select core.has_permission('people.write')));

-- organizations: läs för sponsor/people-läsare, skriv för sponsor.write
create policy organizations_select on core.organizations for select to authenticated
  using ((select core.has_permission('sponsor.read')) or (select core.has_permission('people.read')));
create policy organizations_write on core.organizations for all to authenticated
  using ((select core.has_permission('sponsor.write')))
  with check ((select core.has_permission('sponsor.write')));

-- locations: alla inloggade med någon roll behöver kunna välja plats -> läs för inloggade
create policy locations_select on core.locations for select to authenticated using (true);
create policy locations_write on core.locations for all to authenticated
  using ((select core.has_permission('event.manage', event_id)))
  with check ((select core.has_permission('event.manage', event_id)));

-- files: läs om man får se mediabiblioteket, skriv med media.write
create policy files_select on core.files for select to authenticated
  using ((select core.has_permission('media.read')) or created_by = (select auth.uid()));
create policy files_insert on core.files for insert to authenticated
  with check ((select core.has_permission('media.write')) and created_by = (select auth.uid()));
create policy files_modify on core.files for update to authenticated
  using ((select core.has_permission('media.write'))) with check ((select core.has_permission('media.write')));
create policy files_delete on core.files for delete to authenticated
  using ((select core.has_permission('media.write')));

-- roller/behörigheter: läsbara för den som hanterar användare, skrivbara av roles.manage
create policy permissions_select on core.permissions for select to authenticated
  using ((select core.has_permission('users.read')));
create policy roles_select on core.roles for select to authenticated
  using ((select core.has_permission('users.read')));
create policy role_permissions_select on core.role_permissions for select to authenticated
  using ((select core.has_permission('users.read')));
create policy roles_write on core.roles for all to authenticated
  using ((select core.has_permission('roles.manage')) and not is_system)
  with check ((select core.has_permission('roles.manage')) and not is_system);
create policy role_permissions_write on core.role_permissions for all to authenticated
  using ((select core.has_permission('roles.manage')))
  with check ((select core.has_permission('roles.manage')));

-- role_assignments: se egna, eller alla med users.read; tilldela med users.manage (+ guard-trigger)
create policy role_assignments_select on core.role_assignments for select to authenticated
  using (profile_id = (select auth.uid()) or (select core.has_permission('users.read')));
create policy role_assignments_write on core.role_assignments for all to authenticated
  using ((select core.has_permission('users.manage')))
  with check ((select core.has_permission('users.manage')));

-- devices: hanteras av devices.manage. Kolumnen secret_hash exponeras aldrig (kolumn-grants).
create policy devices_select on core.devices for select to authenticated
  using ((select core.has_permission('devices.manage')));
create policy devices_write on core.devices for all to authenticated
  using ((select core.has_permission('devices.manage')))
  with check ((select core.has_permission('devices.manage')));

revoke all on all tables in schema core from public, anon, authenticated;
grant select, insert, update, delete on core.events, core.organizations, core.locations, core.files,
  core.persons, core.roles, core.role_permissions, core.role_assignments to authenticated;
grant select on core.permissions to authenticated;
grant select on core.profiles to authenticated;
grant update (display_name, locale) on core.profiles to authenticated;   -- kind/active ändras bara av service_role
grant select (id, profile_id, name, kind, event_id, location_id, enrolled_at, last_seen_at, revoked_at, created_at)
  on core.devices to authenticated;
grant insert (name, kind, event_id, location_id), update (name, location_id, revoked_at)
  on core.devices to authenticated;
grant all on all tables in schema core to service_role;

-- audit-triggers på känsliga/viktiga tabeller (secret_hash loggas aldrig)
select audit.attach('core.events');
select audit.attach('core.role_assignments');
select audit.attach('core.roles');
select audit.attach('core.role_permissions');
select audit.attach('core.devices', array['secret_hash', 'enrollment_code_hash']);
select audit.attach('core.persons');
select audit.attach('core.organizations');
select audit.attach('cms.news_articles', '{}', true);
select audit.attach('sponsor.sponsorships', '{}', true);
select audit.attach('staff.ledger_entries');
select audit.attach('bar.requests');

-- -----------------------------------------------------------------------------
-- 8. Publika vyer (anon). Vyerna ägs av migrationsrollen och kringgår därför RLS på
--    basetabellerna med flit: de exponerar BARA publicerade rader och utvalda kolumner.
--    Basetabellerna har inga anon-grants alls.
-- -----------------------------------------------------------------------------
create or replace view pub.events as
  select e.id, e.slug, e.year, e.name, e.stage, e.starts_at, e.ends_at, e.tickets_release_at, e.is_current
  from core.events e
  where e.stage <> 'draft';

create or replace view pub.news as
  select n.id, n.event_id, n.slug, n.title, n.excerpt, n.body, n.image_id,
         coalesce(n.publish_at, n.published_at) as published_at
  from cms.news_articles n
  where n.status = 'published'
    and (n.publish_at is null or n.publish_at <= now());

create or replace view pub.sponsors as
  select s.id, s.event_id, o.name, o.slug, o.website, s.description, s.logo_id,
         t.slug as tier_slug, t.name as tier_name, t.rank as tier_rank, s.sort_order
  from sponsor.sponsorships s
  join core.organizations o on o.id = s.organization_id and o.active
  left join sponsor.tiers t on t.id = s.tier_id and t.is_public
  where s.status = 'published';

revoke all on pub.events, pub.news, pub.sponsors from public;
grant select on pub.events, pub.news, pub.sponsors to anon, authenticated;

-- -----------------------------------------------------------------------------
-- 9. Realtime och storage (skyddade så att filen går att köra även utan Supabase)
-- -----------------------------------------------------------------------------
do $$
declare
  t text;
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    foreach t in array array['bar.requests', 'bar.kitchen_orders'] loop
      begin
        execute format('alter publication supabase_realtime add table %s', t);
      exception when duplicate_object then
        null;  -- låg redan i publikationen
      end;
    end loop;
  end if;
end
$$;

do $$
begin
  if to_regclass('storage.buckets') is null then
    return;
  end if;

  insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types) values
    ('public-media', 'public-media', true, 5242880,
       array['image/jpeg', 'image/png', 'image/webp']),
    ('private-docs', 'private-docs', false, 20971520,
       array['application/pdf', 'image/jpeg', 'image/png'])
  on conflict (id) do update
    set public = excluded.public,
        file_size_limit = excluded.file_size_limit,
        allowed_mime_types = excluded.allowed_mime_types;

  -- public-media: alla kan läsa objekt (bucketen är public), bara media.write får skriva.
  execute 'drop policy if exists "public_media_write" on storage.objects';
  execute $p$create policy "public_media_write" on storage.objects for insert to authenticated
            with check (bucket_id = 'public-media' and core.has_permission('media.write'))$p$;
  execute 'drop policy if exists "public_media_update" on storage.objects';
  execute $p$create policy "public_media_update" on storage.objects for update to authenticated
            using (bucket_id = 'public-media' and core.has_permission('media.write'))
            with check (bucket_id = 'public-media' and core.has_permission('media.write'))$p$;
  execute 'drop policy if exists "public_media_delete" on storage.objects';
  execute $p$create policy "public_media_delete" on storage.objects for delete to authenticated
            using (bucket_id = 'public-media' and core.has_permission('media.write'))$p$;

  -- private-docs: sponsoravtal m.m. Kräver sponsor.read för läsning, sponsor.write för skrivning.
  execute 'drop policy if exists "private_docs_read" on storage.objects';
  execute $p$create policy "private_docs_read" on storage.objects for select to authenticated
            using (bucket_id = 'private-docs' and core.has_permission('sponsor.read'))$p$;
  execute 'drop policy if exists "private_docs_write" on storage.objects';
  execute $p$create policy "private_docs_write" on storage.objects for insert to authenticated
            with check (bucket_id = 'private-docs' and core.has_permission('sponsor.write'))$p$;
end
$$;

-- -----------------------------------------------------------------------------
-- 10. Seed: behörigheter och roller (idempotent)
-- -----------------------------------------------------------------------------
insert into core.permissions (key, description) values
  ('*',                    'Allt (super_admin)'),
  ('event.manage',         'Skapa/ändra event och platser'),
  ('users.read',           'Se användare, roller och tilldelningar'),
  ('users.manage',         'Skapa användare och tilldela roller'),
  ('roles.manage',         'Ändra rolldefinitioner'),
  ('devices.manage',       'Registrera och spärra enheter (displayer)'),
  ('people.read',          'Läsa personregister'),
  ('people.write',         'Ändra personregister'),
  ('media.read',           'Se mediabibliotek'),
  ('media.write',          'Ladda upp/ändra media'),
  ('cms.read',             'Läsa publicerat innehåll inkl. utkast'),
  ('cms.write',            'Skriva utkast i CMS'),
  ('cms.publish',          'Publicera/avpublicera CMS-innehåll'),
  ('sponsor.read',         'Läsa sponsordata inkl. avtal'),
  ('sponsor.write',        'Ändra sponsordata'),
  ('sponsor.publish',      'Publicera sponsorer'),
  ('planning.read',        'Läsa planering'),
  ('planning.write',       'Ändra planering'),
  ('staff.schedule.read',  'Läsa personalschema'),
  ('staff.schedule.write', 'Ändra personalschema'),
  ('staff.ledger.checkin', 'Stämpla in/ut sig själv'),
  ('staff.ledger.read',    'Läsa personalliggare'),
  ('staff.ledger.write',   'Stämpla andra / rätta personalliggare'),
  ('bar.request.create',   'Skapa påfyllnings- och anropsförfrågningar'),
  ('bar.request.read',     'Se alla förfrågningar'),
  ('bar.request.fulfil',   'Hantera förfrågningar'),
  ('bar.kitchen.read',     'Läsa köksorder'),
  ('bar.kitchen.write',    'Hantera köksorder'),
  ('bar.products.write',   'Ändra produkter/lager'),
  ('display.kitchen',      'Köksskärm (endast läsning)'),
  ('display.schedule',     'Schemaskärm (endast läsning)'),
  ('display.exhibition',   'Utställningsskärm (endast läsning)'),
  ('ticketing.read',       'Se biljettdata'),
  ('ticketing.write',      'Hantera biljettinställningar'),
  ('truck.moderate',       'Moderera truckprofiler'),
  ('audit.read',           'Läsa ändringslogg')
on conflict (key) do nothing;

insert into core.roles (key, name, description, requires_mfa, is_system) values
  ('super_admin',      'Superadmin',            'Allt. Kräver MFA.',                                   true,  true),
  ('event_admin',      'Eventadministratör',    'Hela eventet utom rollhantering.',                    true,  true),
  ('content_editor',   'Redaktör',              'Skriver utkast i CMS.',                               true,  true),
  ('content_publisher','Publicerare',           'Redaktör som även publicerar.',                       true,  true),
  ('sponsor_manager',  'Sponsoransvarig',       'Sponsorer, avtal och publicering.',                   true,  true),
  ('planner',          'Planerare',             'Planering, schema och bemanning.',                    false, true),
  ('staff_manager',    'Personalansvarig',      'Schema, personalliggare och personregister.',         false, true),
  ('ticket_admin',     'Biljettansvarig',       'Biljettdata.',                                        true,  true),
  ('truck_moderator',  'Truckmoderator',        'Godkänner truckprofiler.',                            false, true),
  ('bar_staff',        'Barpersonal',           'Skapar påfyllningsförfrågningar.',                    false, true),
  ('warehouse',        'Lager',                 'Hanterar förfrågningar och produkter.',               false, true),
  ('kitchen',          'Kök',                   'Hanterar köksorder.',                                 false, true),
  ('serving_manager',  'Serveringsansvarig',    'Överblick över bar/kök.',                             false, true),
  ('staff_member',     'Funktionär',            'Ser eget schema, stämplar in/ut.',                    false, true),
  ('ledger_operator',  'Personalliggare-operatör','Stämplar in/ut andra.',                             false, true),
  ('display_kitchen',  'Skärm: kök',            'Enhetsroll, endast läsning.',                         false, true),
  ('display_schedule', 'Skärm: schema',         'Enhetsroll, endast läsning.',                         false, true),
  ('display_exhibition','Skärm: utställning',   'Enhetsroll, endast läsning.',                         false, true)
on conflict (key) do nothing;

with rp(role_key, perm) as (values
  ('super_admin', '*'),
  ('event_admin', 'event.manage'), ('event_admin', 'users.read'), ('event_admin', 'users.manage'),
  ('event_admin', 'devices.manage'), ('event_admin', 'people.read'), ('event_admin', 'people.write'),
  ('event_admin', 'media.read'), ('event_admin', 'media.write'),
  ('event_admin', 'cms.read'), ('event_admin', 'cms.write'), ('event_admin', 'cms.publish'),
  ('event_admin', 'sponsor.read'), ('event_admin', 'sponsor.write'), ('event_admin', 'sponsor.publish'),
  ('event_admin', 'planning.read'), ('event_admin', 'planning.write'),
  ('event_admin', 'staff.schedule.read'), ('event_admin', 'staff.schedule.write'),
  ('event_admin', 'staff.ledger.read'), ('event_admin', 'staff.ledger.write'),
  ('event_admin', 'bar.request.read'), ('event_admin', 'bar.request.fulfil'),
  ('event_admin', 'bar.kitchen.read'), ('event_admin', 'bar.kitchen.write'), ('event_admin', 'bar.products.write'),
  ('event_admin', 'ticketing.read'), ('event_admin', 'truck.moderate'), ('event_admin', 'audit.read'),
  ('content_editor', 'cms.read'), ('content_editor', 'cms.write'), ('content_editor', 'media.read'), ('content_editor', 'media.write'),
  ('content_publisher', 'cms.read'), ('content_publisher', 'cms.write'), ('content_publisher', 'cms.publish'),
  ('content_publisher', 'media.read'), ('content_publisher', 'media.write'),
  ('sponsor_manager', 'sponsor.read'), ('sponsor_manager', 'sponsor.write'), ('sponsor_manager', 'sponsor.publish'),
  ('sponsor_manager', 'media.read'), ('sponsor_manager', 'media.write'),
  ('planner', 'planning.read'), ('planner', 'planning.write'),
  ('planner', 'staff.schedule.read'), ('planner', 'staff.schedule.write'), ('planner', 'people.read'),
  ('staff_manager', 'staff.schedule.read'), ('staff_manager', 'staff.schedule.write'),
  ('staff_manager', 'staff.ledger.read'), ('staff_manager', 'staff.ledger.write'),
  ('staff_manager', 'people.read'), ('staff_manager', 'people.write'),
  ('ticket_admin', 'ticketing.read'), ('ticket_admin', 'ticketing.write'),
  ('truck_moderator', 'truck.moderate'),
  ('bar_staff', 'bar.request.create'),
  ('warehouse', 'bar.request.read'), ('warehouse', 'bar.request.fulfil'), ('warehouse', 'bar.products.write'),
  ('kitchen', 'bar.kitchen.read'), ('kitchen', 'bar.kitchen.write'), ('kitchen', 'bar.request.create'),
  ('serving_manager', 'bar.request.read'), ('serving_manager', 'bar.request.fulfil'),
  ('serving_manager', 'bar.kitchen.read'), ('serving_manager', 'staff.schedule.read'),
  ('staff_member', 'staff.schedule.read'), ('staff_member', 'staff.ledger.checkin'), ('staff_member', 'bar.request.create'),
  ('ledger_operator', 'staff.ledger.read'), ('ledger_operator', 'staff.ledger.write'),
  ('display_kitchen', 'display.kitchen'),
  ('display_schedule', 'display.schedule'), ('display_schedule', 'staff.schedule.read'),
  ('display_exhibition', 'display.exhibition')
)
insert into core.role_permissions (role_id, permission_key)
select r.id, rp.perm
from rp
join core.roles r on r.key = rp.role_key
on conflict do nothing;

-- -----------------------------------------------------------------------------
-- Z. (Utkommenterad) stub för test i REN Postgres, utan Supabase
-- -----------------------------------------------------------------------------
-- do $$ begin
--   if not exists (select 1 from pg_roles where rolname = 'anon') then create role anon nologin; end if;
--   if not exists (select 1 from pg_roles where rolname = 'authenticated') then create role authenticated nologin; end if;
--   if not exists (select 1 from pg_roles where rolname = 'service_role') then create role service_role nologin bypassrls; end if;
-- end $$;
-- create schema if not exists auth;
-- create table if not exists auth.users (
--   id uuid primary key default gen_random_uuid(), email text,
--   raw_app_meta_data jsonb not null default '{}', raw_user_meta_data jsonb not null default '{}');
-- create or replace function auth.uid() returns uuid language sql stable as
--   $f$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $f$;
-- create or replace function auth.jwt() returns jsonb language sql stable as
--   $f$ select coalesce(nullif(current_setting('request.jwt.claims', true), '')::jsonb, '{}'::jsonb) $f$;
