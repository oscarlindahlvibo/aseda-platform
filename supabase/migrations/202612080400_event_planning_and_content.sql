begin;

-- Eventplanering, ekonomi, karta och program

insert into core.permissions (key, description) values
  ('budget.read', 'Läsa budget och utfall'),
  ('budget.write', 'Ändra budgetposter och budgetutfall'),
  ('vendors.read', 'Läsa leverantörer och avtal'),
  ('vendors.write', 'Ändra leverantörer och avtal'),
  ('vendors.read_contacts', 'Läsa leverantörers kontaktuppgifter'),
  ('vendors.write_contacts', 'Ändra leverantörers kontaktuppgifter'),
  ('site.read', 'Läsa områdeskartor och platser'),
  ('site.write', 'Redigera områdeskartor och platser'),
  ('site.publish', 'Publicera områdeskartor och platser'),
  ('program.read', 'Läsa scenschema och bokningar'),
  ('program.write', 'Redigera scenschema och bokningar'),
  ('program.publish', 'Publicera program');

insert into core.role_permissions (role_id, permission_key)
select r.id, p.key
from core.roles r
cross join core.permissions p
where (r.key = 'event_admin' and split_part(p.key, '.', 1) in ('budget', 'vendors', 'site', 'program'))
   or (r.key = 'planner' and p.key in ('site.read', 'site.write', 'program.read', 'program.write', 'vendors.read'));

create table event.vendors (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references core.events,
  organization_id uuid references core.organizations,
  name text not null check (btrim(name) <> ''),
  category text,
  payment_terms text,
  notes text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (event_id, id)
);

create table event.vendor_contacts (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null,
  vendor_id uuid not null,
  name text not null check (btrim(name) <> ''),
  title text,
  email text,
  phone text,
  revision bigint not null default 1,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  foreign key (event_id, vendor_id) references event.vendors (event_id, id) on delete cascade
);
create index vendor_contacts_vendor on event.vendor_contacts (event_id, vendor_id);

-- Logga att kontaktfält har ändrats utan att kopiera kontaktuppgifterna.
create function private.stamp_vendor_contact_revision() returns trigger
language plpgsql set search_path = ''
as $$
begin
  if tg_op = 'INSERT' then
    new.revision := 1;
  else
    new.revision := old.revision
      + ((new.name, new.title, new.email, new.phone) is distinct from
         (old.name, old.title, old.email, old.phone))::integer;
  end if;
  return new;
end;
$$;
revoke all on function private.stamp_vendor_contact_revision() from public, anon, authenticated;
create trigger stamp_vendor_contact_revision before insert or update on event.vendor_contacts
for each row execute function private.stamp_vendor_contact_revision();

create table event.vendor_contracts (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null,
  vendor_id uuid not null,
  title text not null check (btrim(title) <> ''),
  status text not null default 'draft' check (status in ('draft', 'signed', 'fulfilled', 'cancelled')),
  starts_on date,
  ends_on date,
  signed_on date,
  document_id uuid references core.files,
  internal_note text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  foreign key (event_id, vendor_id) references event.vendors (event_id, id),
  check (ends_on >= starts_on),
  check (status not in ('signed', 'fulfilled') or signed_on is not null)
);
create index vendor_contracts_vendor on event.vendor_contracts (event_id, vendor_id);

create table event.milestones (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references core.events,
  title text not null check (btrim(title) <> ''),
  target_date date not null,
  owner_id uuid references core.profiles on delete set null,
  is_gate boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (event_id, id)
);

create table event.tasks (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references core.events,
  milestone_id uuid,
  vendor_id uuid,
  owner_id uuid references core.profiles on delete set null,
  title text not null check (btrim(title) <> ''),
  description text,
  status text not null default 'todo'
    check (status in ('backlog', 'todo', 'in_progress', 'blocked', 'in_review', 'done', 'cancelled')),
  priority text not null default 'normal' check (priority in ('low', 'normal', 'high', 'critical')),
  start_date date,
  due_date date,
  tags text[] not null default '{}',
  deleted_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (event_id, id),
  foreign key (event_id, milestone_id) references event.milestones (event_id, id),
  foreign key (event_id, vendor_id) references event.vendors (event_id, id),
  check (due_date >= start_date)
);
create index tasks_board on event.tasks (event_id, status, due_date) where deleted_at is null;
create index tasks_owner on event.tasks (owner_id, event_id);

create table event.task_assignees (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null,
  task_id uuid not null,
  user_id uuid not null references core.profiles on delete cascade,
  unique (event_id, task_id, user_id),
  foreign key (event_id, task_id) references event.tasks (event_id, id) on delete cascade
);
create index task_assignees_user on event.task_assignees (user_id, event_id);

create table event.task_dependencies (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null,
  task_id uuid not null,
  depends_on_id uuid not null,
  kind text not null default 'FS' check (kind in ('FS', 'SS', 'FF')),
  lag_days integer not null default 0,
  unique (event_id, task_id, depends_on_id),
  foreign key (event_id, task_id) references event.tasks (event_id, id) on delete cascade,
  foreign key (event_id, depends_on_id) references event.tasks (event_id, id) on delete cascade,
  check (task_id <> depends_on_id)
);
create index task_dependencies_predecessor on event.task_dependencies (event_id, depends_on_id);

-- En skrivning per graf serialiserar nya kanter även vid högre isoleringsnivå.
create table event.task_dependency_locks (
  event_id uuid primary key references core.events on delete cascade
);
alter table event.task_dependency_locks enable row level security;
revoke all on event.task_dependency_locks from public, anon, authenticated;

create function private.check_task_dependency() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  insert into event.task_dependency_locks (event_id) values (new.event_id)
  on conflict (event_id) do update set event_id = excluded.event_id;

  if exists (
    with recursive predecessors(id) as (
      select new.depends_on_id
      union
      select d.depends_on_id
      from event.task_dependencies d
      join predecessors p on p.id = d.task_id
      where d.event_id = new.event_id
    )
    select from predecessors where id = new.task_id
  ) then
    raise exception 'Uppgiftsberoendet bildar en cykel' using errcode = '23514';
  end if;
  return null;
end;
$$;
create trigger check_task_dependency after insert or update of task_id, depends_on_id
on event.task_dependencies for each row execute function private.check_task_dependency();
revoke all on function private.check_task_dependency() from public, anon, authenticated;

create table event.checklists (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references core.events,
  task_id uuid,
  title text not null check (btrim(title) <> ''),
  owner_id uuid references core.profiles on delete set null,
  due_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (event_id, id),
  foreign key (event_id, task_id) references event.tasks (event_id, id)
);
create index checklists_task on event.checklists (event_id, task_id);

create table event.checklist_items (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null,
  checklist_id uuid not null,
  label text not null check (btrim(label) <> ''),
  sort_order integer not null default 0,
  assignee_id uuid references core.profiles on delete set null,
  due_at timestamptz,
  requires_note boolean not null default false,
  note text,
  done boolean not null default false,
  done_at timestamptz,
  done_by uuid references core.profiles on delete set null,
  updated_at timestamptz not null default now(),
  foreign key (event_id, checklist_id) references event.checklists (event_id, id) on delete cascade,
  check (not done or not requires_note or nullif(btrim(note), '') is not null)
);
create index checklist_items_order on event.checklist_items (event_id, checklist_id, sort_order);

create function private.stamp_checklist_completion() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if not new.done then
    new.done_at := null;
    new.done_by := null;
  elsif tg_op = 'INSERT' or not old.done then
    new.done_at := clock_timestamp();
    new.done_by := auth.uid();
  else
    new.done_at := old.done_at;
    -- Tillåt att en borttagen profil rensas av referensvillkoret.
    if new.done_by is not null or exists (select from core.profiles where id = old.done_by) then
      new.done_by := old.done_by;
    end if;
  end if;
  return new;
end;
$$;
revoke all on function private.stamp_checklist_completion() from public, anon, authenticated;
create trigger stamp_checklist_completion before insert or update on event.checklist_items
for each row execute function private.stamp_checklist_completion();

create table event.budget_categories (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references core.events,
  name text not null check (btrim(name) <> ''),
  direction text not null check (direction in ('expense', 'income')),
  sort_order integer not null default 0,
  updated_at timestamptz not null default now(),
  unique (event_id, id),
  unique (event_id, direction, name)
);

create table event.budget_lines (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null,
  category_id uuid not null,
  name text not null check (btrim(name) <> ''),
  account_hint text,
  planned_ore bigint not null default 0 check (planned_ore >= 0),
  forecast_ore bigint check (forecast_ore >= 0),
  updated_at timestamptz not null default now(),
  unique (event_id, id),
  foreign key (event_id, category_id) references event.budget_categories (event_id, id)
);
create index budget_lines_category on event.budget_lines (event_id, category_id);

create table event.budget_entries (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null,
  line_id uuid not null,
  vendor_id uuid,
  attachment_id uuid references core.files,
  description text not null check (btrim(description) <> ''),
  amount_ore bigint not null check (amount_ore <> 0),
  status text not null default 'committed' check (status in ('committed', 'invoiced', 'paid', 'cancelled')),
  invoice_number text,
  due_on date,
  paid_on date,
  updated_at timestamptz not null default now(),
  foreign key (event_id, line_id) references event.budget_lines (event_id, id),
  foreign key (event_id, vendor_id) references event.vendors (event_id, id),
  check ((status = 'paid') = (paid_on is not null))
);
create index budget_entries_line on event.budget_entries (event_id, line_id);

-- Samma utfall räknas upp genom nivåerna när den underliggande posten byter status.
create view event.v_budget_line_status with (security_invoker = true) as
select l.id, l.event_id, l.category_id, c.direction, l.name, l.account_hint, l.planned_ore,
  coalesce(t.committed_ore, 0) as committed_ore,
  coalesce(t.invoiced_ore, 0) as invoiced_ore,
  coalesce(t.paid_ore, 0) as paid_ore,
  coalesce(l.forecast_ore, greatest(l.planned_ore, t.committed_ore)) as forecast_ore
from event.budget_lines l
join event.budget_categories c on (c.event_id, c.id) = (l.event_id, l.category_id)
left join lateral (
  select sum(e.amount_ore) filter (where e.status <> 'cancelled') as committed_ore,
    sum(e.amount_ore) filter (where e.status in ('invoiced', 'paid')) as invoiced_ore,
    sum(e.amount_ore) filter (where e.status = 'paid') as paid_ore
  from event.budget_entries e
  where (e.event_id, e.line_id) = (l.event_id, l.id)
) t on true;

create table event.site_maps (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references core.events,
  name text not null check (btrim(name) <> ''),
  slug text not null check (slug ~ '^[a-z0-9]+(-[a-z0-9]+)*$'),
  center_lon numeric check (center_lon between -180 and 180),
  center_lat numeric check (center_lat between -90 and 90),
  status core.publish_status not null default 'draft',
  published_at timestamptz,
  updated_at timestamptz not null default now(),
  unique (event_id, slug),
  unique (event_id, id),
  check ((center_lon is null) = (center_lat is null))
);

create table event.site_features (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null,
  map_id uuid not null,
  name text not null check (btrim(name) <> ''),
  layer text not null default 'public' check (layer in ('public', 'production', 'safety', 'utilities')),
  kind text not null check (kind in ('zone', 'place', 'route')),
  geometry jsonb not null,
  public_description text,
  internal_note text,
  capacity integer check (capacity >= 0),
  owner_id uuid references core.profiles on delete set null,
  status core.publish_status not null default 'draft',
  published_at timestamptz,
  updated_at timestamptz not null default now(),
  foreign key (event_id, map_id) references event.site_maps (event_id, id),
  check ((
    jsonb_typeof(geometry) = 'object'
    and geometry - 'type' - 'coordinates' = '{}'::jsonb
    and jsonb_typeof(geometry -> 'coordinates') = 'array'
    and not jsonb_path_exists(geometry -> 'coordinates',
      'strict $.** ? (@.type() != "array" && @.type() != "number")')
    and case kind
      when 'zone' then geometry ->> 'type' in ('Polygon', 'MultiPolygon')
      when 'place' then geometry ->> 'type' = 'Point'
      when 'route' then geometry ->> 'type' in ('LineString', 'MultiLineString')
    end
  ) is true),
  check (status <> 'published' or layer = 'public')
);
create index site_features_map on event.site_features (event_id, map_id);

create table event.stages (
  id bigint generated always as identity primary key,
  event_id uuid not null references core.events,
  name text not null check (btrim(name) <> ''),
  min_changeover_minutes integer not null default 0 check (min_changeover_minutes >= 0),
  status core.publish_status not null default 'draft',
  published_at timestamptz,
  updated_at timestamptz not null default now(),
  unique (event_id, id),
  unique (event_id, name)
);

-- En bokning per artist och event. Arvoden hanteras med budgetbehörighet.
create table event.artists (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references core.events,
  name text not null check (btrim(name) <> ''),
  updated_at timestamptz not null default now(),
  unique (event_id, id)
);

create table event.bookings (
  id bigint generated always as identity primary key,
  event_id uuid not null,
  artist_id uuid not null,
  status text not null default 'inquiry'
    check (status in ('inquiry', 'negotiating', 'confirmed', 'contracted', 'settled', 'completed', 'cancelled')),
  internal_note text,
  updated_at timestamptz not null default now(),
  unique (event_id, id),
  unique (event_id, artist_id),
  foreign key (event_id, artist_id) references event.artists (event_id, id)
);

create table event.program_slots (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references core.events,
  stage_id bigint,
  booking_id bigint,
  title text not null check (btrim(title) <> ''),
  description text,
  internal_note text,
  kind text not null default 'performance'
    check (kind in ('performance', 'soundcheck', 'changeover', 'ceremony', 'parade', 'other')),
  starts_at timestamptz not null,
  ends_at timestamptz not null,
  during tstzrange generated always as (tstzrange(starts_at, ends_at, '[)')) stored,
  status core.publish_status not null default 'draft',
  cancelled boolean not null default false,
  published_at timestamptz,
  updated_at timestamptz not null default now(),
  foreign key (event_id, stage_id) references event.stages (event_id, id),
  foreign key (event_id, booking_id) references event.bookings (event_id, id),
  check (ends_at > starts_at),
  check (status <> 'published' or (not cancelled and kind not in ('soundcheck', 'changeover'))),
  -- Punktintervall ger GiST-jämförelse med Postgres inbyggda operatorklass.
  exclude using gist (numrange(stage_id::numeric, stage_id::numeric, '[]') with =, during with &&)
    where (stage_id is not null and not cancelled and status <> 'archived'),
  exclude using gist (numrange(booking_id::numeric, booking_id::numeric, '[]') with =, during with &&)
    where (booking_id is not null and not cancelled and status <> 'archived')
);
create index program_slots_schedule on event.program_slots (event_id, starts_at);
create index program_slots_stage on event.program_slots (event_id, stage_id);
create index program_slots_booking on event.program_slots (event_id, booking_id);

create table event.rider_requirements (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null,
  booking_id bigint not null,
  category text not null check (btrim(category) <> ''),
  description text not null check (btrim(description) <> ''),
  fulfilled boolean not null default false,
  updated_at timestamptz not null default now(),
  foreign key (event_id, booking_id) references event.bookings (event_id, id)
);
create index rider_requirements_booking on event.rider_requirements (event_id, booking_id);

create view event.v_program_conflicts with (security_invoker = true) as
with ordered as (
  select p.id, p.event_id, p.stage_id, p.starts_at,
    lag(p.id) over by_stage as previous_id,
    lag(p.ends_at) over by_stage as previous_end
  from event.program_slots p
  where p.stage_id is not null and not p.cancelled and p.status <> 'archived'
  window by_stage as (partition by p.stage_id order by p.starts_at, p.id)
)
select p.event_id, p.stage_id, p.id as slot_id, p.previous_id,
  p.starts_at - p.previous_end as changeover_time, s.min_changeover_minutes
from ordered p
join event.stages s on (s.event_id, s.id) = (p.event_id, p.stage_id)
where p.starts_at - p.previous_end < make_interval(mins => s.min_changeover_minutes);

create view pub.program as
select p.id, p.event_id, p.title, p.description, p.kind, p.starts_at, p.ends_at, p.published_at,
  p.stage_id, s.name as stage_name
from event.program_slots p
join pub.events e on e.id = p.event_id
left join event.stages s on (s.event_id, s.id) = (p.event_id, p.stage_id)
where p.status = 'published' and not p.cancelled
  and (p.stage_id is null or s.status = 'published');

create view pub.site_maps as
select m.id, m.event_id, m.slug, m.name, m.center_lon, m.center_lat, m.published_at
from event.site_maps m
join pub.events e on e.id = m.event_id
where m.status = 'published';

create view pub.map_pois as
select f.id, f.event_id, f.map_id, f.name, f.kind, f.geometry, f.public_description
from event.site_features f
join pub.site_maps m on (m.event_id, m.id) = (f.event_id, f.map_id)
where f.status = 'published' and f.layer = 'public';

create function private.guard_event_row_identity() returns trigger
language plpgsql set search_path = ''
as $$
begin
  if (new.event_id, new.id) is distinct from (old.event_id, old.id) then
    raise exception 'En posts id och event kan inte ändras' using errcode = '23514';
  end if;
  return new;
end;
$$;
revoke all on function private.guard_event_row_identity() from public, anon, authenticated;

do $$
declare
  entry record;
  read_rule text;
  write_rule text;
begin
  for entry in select * from (values
    ('tasks', 'planning.read', 'planning.write', null, true),
    ('milestones', 'planning.read', 'planning.write', null, true),
    ('checklists', 'planning.read', 'planning.write', null, true),
    ('checklist_items', 'planning.read', 'planning.write', null, true),
    ('task_assignees', 'planning.read', 'planning.write', null, false),
    ('task_dependencies', 'planning.read', 'planning.write', null, false),
    ('vendors', 'vendors.read', 'vendors.write', null, true),
    ('vendor_contracts', 'vendors.read', 'vendors.write', null, true),
    ('vendor_contacts', 'vendors.read_contacts', 'vendors.write_contacts', null, true),
    ('budget_categories', 'budget.read', 'budget.write', null, true),
    ('budget_lines', 'budget.read', 'budget.write', null, true),
    ('budget_entries', 'budget.read', 'budget.write', null, true),
    ('site_maps', 'site.read', 'site.write', 'site.publish', true),
    ('site_features', 'site.read', 'site.write', 'site.publish', true),
    ('stages', 'program.read', 'program.write', 'program.publish', true),
    ('program_slots', 'program.read', 'program.write', 'program.publish', true),
    ('artists', 'program.read', 'program.write', null, true),
    ('bookings', 'program.read', 'program.write', null, true),
    ('rider_requirements', 'program.read', 'program.write', null, true)
  ) as config(relation_name, read_permission, write_permission, publish_permission, timestamps)
  loop
    read_rule := format('(select core.has_permission(%L, event_id))', entry.read_permission);
    write_rule := format('(select core.has_permission(%L, event_id))', entry.write_permission);
    if entry.read_permission = 'budget.read' then
      read_rule := read_rule || ' and (select auth.jwt() ->> ''aal'') = ''aal2''';
      write_rule := write_rule || ' and (select auth.jwt() ->> ''aal'') = ''aal2''';
    end if;
    execute format('alter table event.%I enable row level security', entry.relation_name);
    execute format('revoke all on event.%I from public, anon, authenticated', entry.relation_name);
    execute format('grant select, insert, update, delete on event.%I to authenticated', entry.relation_name);
    execute format('create policy event_read on event.%I for select to authenticated using (%s)',
      entry.relation_name, read_rule);
    execute format('create policy event_insert on event.%I for insert to authenticated with check (%s)',
      entry.relation_name, write_rule);
    execute format('create policy event_update on event.%I for update to authenticated using (%s) with check (%s)',
      entry.relation_name, write_rule, write_rule);
    execute format('create policy event_delete on event.%I for delete to authenticated using (%s)',
      entry.relation_name, write_rule);
    execute format('create trigger guard_event_row_identity before update on event.%I
      for each row execute function private.guard_event_row_identity()', entry.relation_name);
    if entry.publish_permission is not null then
      execute format('create trigger guard_publish before insert or update or delete on event.%I
        for each row execute function core.guard_publish(%L)', entry.relation_name, entry.publish_permission);
    end if;
    if entry.timestamps then
      execute format('create trigger set_updated_at before update on event.%I
        for each row execute function core.set_updated_at()', entry.relation_name);
    end if;
    perform audit.attach(format('event.%I', entry.relation_name)::regclass,
      case when entry.relation_name = 'vendor_contacts' then array['name', 'title', 'email', 'phone'] else array['updated_at'] end);
  end loop;
end;
$$;

-- Budgetbehörigheten gäller också budgetbelopp som finns i ändringsloggen.
create policy event_budget_audit_access on audit.log as restrictive for select to authenticated
using (schema_name <> 'event' or table_name not in ('budget_categories', 'budget_lines', 'budget_entries')
  or ((select core.has_permission('budget.read', event_id)) and (select auth.jwt() ->> 'aal') = 'aal2'));

revoke all on event.v_budget_line_status, event.v_program_conflicts, pub.program, pub.site_maps, pub.map_pois
  from public, anon, authenticated;
grant select on event.v_budget_line_status, event.v_program_conflicts to authenticated;
grant select on pub.program, pub.site_maps, pub.map_pois to anon, authenticated;

-- Webbinnehåll och granskning

create type cms.content_kind as enum ('page', 'faq_category', 'faq_item', 'news', 'hero', 'gallery', 'menu', 'landing');

insert into core.permissions (key, description) values
  ('cms.review_settings', 'Ändra kraven på oberoende granskning av webbinnehåll');

insert into core.role_permissions (role_id, permission_key)
select id, 'cms.review_settings' from core.roles where key = 'event_admin';

create table cms.content_pages (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references core.events,
  kind cms.content_kind not null,
  created_at timestamptz not null default now(),
  unique (event_id, id)
);

create table cms.content_page_locales (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null,
  page_id uuid not null,
  locale text not null default 'sv' check (locale in ('sv', 'en')),
  slug text not null check (slug ~ '^[a-z0-9]+(-[a-z0-9]+)*$'),
  unique (event_id, id),
  unique (page_id, locale),
  unique (event_id, locale, slug),
  foreign key (event_id, page_id) references cms.content_pages (event_id, id)
);

create table cms.content_versions (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null,
  locale_id uuid not null,
  based_on_version_id uuid,
  title text not null check (btrim(title) <> ''),
  summary text,
  blocks jsonb not null check (jsonb_typeof(blocks) = 'array'),
  schema_version integer not null default 1 check (schema_version > 0),
  sort_order integer not null default 0,
  seo_title text,
  seo_description text,
  noindex boolean not null default false,
  author_id uuid default auth.uid(),
  created_at timestamptz not null default now(),
  unique (event_id, locale_id, id),
  foreign key (event_id, locale_id) references cms.content_page_locales (event_id, id),
  foreign key (event_id, locale_id, based_on_version_id) references cms.content_versions (event_id, locale_id, id),
  check (id <> based_on_version_id)
);
create index content_versions_history on cms.content_versions (event_id, locale_id, created_at desc);

create table cms.content_reviews (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null,
  locale_id uuid not null,
  version_id uuid not null unique,
  state text not null default 'in_review' check (state in ('in_review', 'approved', 'changes_requested')),
  submitted_by uuid not null,
  submitted_at timestamptz not null default clock_timestamp(),
  reviewed_by uuid,
  reviewed_at timestamptz,
  note text,
  foreign key (event_id, locale_id, version_id) references cms.content_versions (event_id, locale_id, id),
  check (
    (state = 'in_review' and reviewed_by is null and reviewed_at is null)
    or (state <> 'in_review' and reviewed_by is not null and reviewed_at is not null)
  )
);
create index content_reviews_queue on cms.content_reviews (event_id, state, submitted_at);

create table cms.content_review_rules (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references core.events,
  kind cms.content_kind not null,
  require_second_reviewer boolean not null,
  unique (event_id, kind)
);

-- En publicerad ögonblicksbild per språkpost. Versioner är separata och oföränderliga.
create table cms.content_published (
  id uuid primary key,
  event_id uuid not null,
  version_id uuid not null,
  title text not null,
  summary text,
  blocks jsonb not null,
  schema_version integer not null,
  sort_order integer not null,
  seo_title text,
  seo_description text,
  noindex boolean not null,
  status core.publish_status not null default 'published' check (status = 'published'),
  published_at timestamptz not null default clock_timestamp(),
  published_by uuid not null,
  foreign key (event_id, id, version_id) references cms.content_versions (event_id, locale_id, id)
);
create index content_published_event on cms.content_published (event_id, id);

create trigger content_published_guard before insert or update or delete on cms.content_published
for each row execute function core.guard_publish('cms.publish');

create trigger content_version_immutable before update or delete on cms.content_versions
for each row execute function audit.deny_mutation();
create trigger content_versions_no_truncate before truncate on cms.content_versions
for each statement execute function audit.deny_mutation();

create function private.validate_content_blocks(p_blocks jsonb, p_kind cms.content_kind, p_schema_version integer)
returns void
language plpgsql set search_path = ''
as $$
declare
  block jsonb;
  block_type text;
begin
  if p_schema_version <> 1 then
    raise exception 'Blockformatet stöds inte för publicering' using errcode = '23514';
  end if;
  if jsonb_array_length(p_blocks) = 0 then
    raise exception 'Innehållet måste ha minst ett block' using errcode = '23514';
  end if;
  if p_kind = 'hero' and (jsonb_array_length(p_blocks) <> 1 or p_blocks -> 0 ->> 'type' is distinct from 'hero') then
    raise exception 'Hero-innehåll måste bestå av ett hero-block' using errcode = '23514';
  end if;
  for block in select value from jsonb_array_elements(p_blocks)
  loop
    block_type := block ->> 'type';
    if jsonb_typeof(block) is distinct from 'object'
      or nullif(btrim(block_type), '') is null
      or jsonb_typeof(block -> 'type') is distinct from 'string'
      or jsonb_typeof(block -> 'props') is distinct from 'object'
      or (block ? 'children' and jsonb_typeof(block -> 'children') is distinct from 'array') then
      raise exception 'Varje block behöver en typ och ett egenskapsobjekt' using errcode = '23514';
    end if;
    if (block_type = 'image' or (block_type = 'hero' and (block -> 'props') ? 'image'))
      and (jsonb_typeof(block -> 'props' -> 'alt') is distinct from 'string'
        or nullif(btrim(block -> 'props' ->> 'alt'), '') is null) then
      raise exception 'Bildblock behöver en alternativtext' using errcode = '23514';
    end if;
    if block ? 'children' and jsonb_array_length(block -> 'children') > 0 then
      perform private.validate_content_blocks(block -> 'children', 'page', p_schema_version);
    end if;
  end loop;
end;
$$;

create function cms.submit_content_version(p_version_id uuid)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  version cms.content_versions%rowtype;
begin
  select * into version from cms.content_versions where id = p_version_id;
  if not found or auth.uid() is null or not core.has_permission('cms.write', version.event_id) then
    raise exception 'Saknar behörighet att skicka versionen till granskning' using errcode = '42501';
  end if;

  insert into cms.content_reviews (event_id, locale_id, version_id, submitted_by)
  values (version.event_id, version.locale_id, version.id, auth.uid())
  on conflict (version_id) do nothing;
end;
$$;

create function cms.review_content_version(p_version_id uuid, p_approve boolean, p_note text default null)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  version cms.content_versions%rowtype;
  content_kind cms.content_kind;
  second_reviewer boolean;
begin
  select * into version from cms.content_versions where id = p_version_id;
  if not found or auth.uid() is null or not core.has_permission('cms.publish', version.event_id)
    or (auth.jwt() ->> 'aal') is distinct from 'aal2' then
    raise exception 'Saknar behörighet att granska versionen' using errcode = '42501';
  end if;
  if p_approve is null then
    raise exception 'Ange om versionen ska godkännas' using errcode = '23514';
  end if;

  select p.kind, coalesce(r.require_second_reviewer, p.kind in ('page', 'hero'))
    into strict content_kind, second_reviewer
  from cms.content_page_locales l
  join cms.content_pages p on (p.event_id, p.id) = (l.event_id, l.page_id)
  left join cms.content_review_rules r on (r.event_id, r.kind) = (p.event_id, p.kind)
  where l.id = version.locale_id;

  if p_approve then
    if second_reviewer and version.author_id = auth.uid() then
      raise exception 'Versionen måste godkännas av någon annan än författaren' using errcode = '42501';
    end if;
    perform private.validate_content_blocks(version.blocks, content_kind, version.schema_version);
  elsif nullif(btrim(p_note), '') is null then
    raise exception 'Beskriv vad som behöver ändras' using errcode = '23514';
  end if;

  update cms.content_reviews
  set state = case when p_approve then 'approved' else 'changes_requested' end,
    reviewed_by = auth.uid(), reviewed_at = clock_timestamp(), note = p_note
  where version_id = version.id and state = 'in_review';

  if not found then
    raise exception 'Versionen väntar inte på granskning' using errcode = '23514';
  end if;
end;
$$;

create function cms.publish_page_locale(p_version_id uuid)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  version cms.content_versions%rowtype;
begin
  select * into version from cms.content_versions where id = p_version_id;
  if not found or auth.uid() is null or not core.has_permission('cms.publish', version.event_id)
    or (auth.jwt() ->> 'aal') is distinct from 'aal2' then
    raise exception 'Saknar behörighet att publicera versionen' using errcode = '42501';
  end if;

  perform 1 from cms.content_page_locales where id = version.locale_id for update;
  if not exists (select from cms.content_reviews where version_id = version.id and state = 'approved') then
    raise exception 'Versionen måste vara godkänd före publicering' using errcode = '23514';
  end if;

  insert into cms.content_published (
    id, event_id, version_id, title, summary, blocks, schema_version, sort_order,
    seo_title, seo_description, noindex, published_by
  ) values (
    version.locale_id, version.event_id, version.id, version.title, version.summary,
    version.blocks, version.schema_version, version.sort_order, version.seo_title,
    version.seo_description, version.noindex, auth.uid()
  )
  on conflict (id) do update set
    version_id = excluded.version_id, title = excluded.title, summary = excluded.summary,
    blocks = excluded.blocks, schema_version = excluded.schema_version, sort_order = excluded.sort_order,
    seo_title = excluded.seo_title, seo_description = excluded.seo_description, noindex = excluded.noindex,
    published_at = excluded.published_at, published_by = excluded.published_by
  where cms.content_published.version_id <> excluded.version_id;
end;
$$;

create function cms.unpublish_page_locale(p_locale_id uuid)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  target_event uuid;
begin
  select event_id into target_event from cms.content_page_locales where id = p_locale_id;
  if not found or auth.uid() is null or not core.has_permission('cms.publish', target_event)
    or (auth.jwt() ->> 'aal') is distinct from 'aal2' then
    raise exception 'Saknar behörighet att avpublicera innehållet' using errcode = '42501';
  end if;

  perform 1 from cms.content_page_locales where id = p_locale_id for update;
  delete from cms.content_published where id = p_locale_id;
end;
$$;

do $$
declare
  relation_name text;
begin
  foreach relation_name in array array['content_pages', 'content_page_locales', 'content_versions',
    'content_reviews', 'content_published', 'content_review_rules']
  loop
    execute format('alter table cms.%I enable row level security', relation_name);
    execute format('revoke all on cms.%I from public, anon, authenticated', relation_name);
    execute format('grant select on cms.%I to authenticated', relation_name);
    execute format('create policy content_read on cms.%I for select to authenticated
      using ((select core.has_permission(''cms.read'', event_id)))', relation_name);
    if relation_name in ('content_pages', 'content_page_locales', 'content_versions') then
      execute format('create policy content_insert on cms.%I for insert to authenticated
        with check ((select core.has_permission(''cms.write'', event_id)))', relation_name);
    end if;
    perform audit.attach(format('cms.%I', relation_name)::regclass,
      case when relation_name in ('content_versions', 'content_published') then array['blocks'] else array['updated_at'] end);
  end loop;
end;
$$;

create policy content_review_rules_write on cms.content_review_rules for all to authenticated
using ((select core.has_permission('cms.review_settings', event_id)) and (select auth.jwt() ->> 'aal') = 'aal2')
with check ((select core.has_permission('cms.review_settings', event_id)) and (select auth.jwt() ->> 'aal') = 'aal2');

-- Slug, språk och typ är stabila. Publicering sker endast via funktionen ovan.
grant insert (id, event_id, kind) on cms.content_pages to authenticated;
grant insert (id, event_id, page_id, locale, slug) on cms.content_page_locales to authenticated;
grant insert (id, event_id, locale_id, based_on_version_id, title, summary, blocks, schema_version,
  sort_order, seo_title, seo_description, noindex) on cms.content_versions to authenticated;
grant insert (event_id, kind, require_second_reviewer),
  update (require_second_reviewer), delete on cms.content_review_rules to authenticated;

revoke all on function private.validate_content_blocks(jsonb, cms.content_kind, integer),
  cms.submit_content_version(uuid), cms.review_content_version(uuid, boolean, text),
  cms.publish_page_locale(uuid), cms.unpublish_page_locale(uuid)
from public, anon, authenticated;
grant execute on function cms.submit_content_version(uuid), cms.review_content_version(uuid, boolean, text),
  cms.publish_page_locale(uuid), cms.unpublish_page_locale(uuid) to authenticated;

create view pub.content as
select l.id, l.page_id, l.event_id, p.kind, l.locale, l.slug, s.title, s.summary, s.blocks,
  s.schema_version, s.sort_order, s.seo_title, s.seo_description, s.noindex, s.published_at
from cms.content_published s
join cms.content_page_locales l on (l.event_id, l.id) = (s.event_id, s.id)
join cms.content_pages p on (p.event_id, p.id) = (l.event_id, l.page_id)
join pub.events e on e.id = s.event_id;

create view pub.content_news as select * from pub.content where kind = 'news';
create view pub.faq as select * from pub.content where kind in ('faq_category', 'faq_item');
create view pub.hero as select * from pub.content where kind = 'hero';

revoke all on pub.content, pub.content_news, pub.faq, pub.hero from public, anon, authenticated;
grant select on pub.content, pub.content_news, pub.faq, pub.hero to anon, authenticated;

commit;
