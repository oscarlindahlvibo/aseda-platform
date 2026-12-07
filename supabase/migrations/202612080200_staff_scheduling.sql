begin;

-- Funktionärsprofiler är eventbundna. Ett konto kan kopplas till en profil per event.
insert into core.permissions (key, description) values
  ('staff.manage', 'Hantera funktionärsprofiler, tillgänglighet och schema'),
  ('staff.ledger.archive', 'Spärra och läsa arkiverad personalliggare');

insert into core.role_permissions (role_id, permission_key)
select id, 'staff.manage' from core.roles where key in ('event_admin', 'staff_manager')
union all
select id, 'staff.ledger.archive' from core.roles where key = 'event_admin';

create table staff.teams (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references core.events on delete cascade,
  code text not null,
  name text not null,
  unique (event_id, id),
  unique (event_id, code)
);

create table staff.work_sites (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references core.events on delete cascade,
  name text not null,
  address text,
  requires_ledger boolean not null default false,
  unique (event_id, id)
);

create table staff.staff_positions (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references core.events on delete cascade,
  team_id uuid not null,
  name text not null,
  min_age integer not null default 15 check (min_age >= 0),
  unique (event_id, id),
  foreign key (event_id, team_id) references staff.teams (event_id, id)
);

create table staff.staff_members (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references core.events on delete cascade,
  user_id uuid references core.profiles on delete set null,
  primary_team_id uuid,
  full_name text not null check (btrim(full_name) <> ''),
  email text,
  phone text,
  birth_date date,
  notes_admin text,
  status text not null default 'applied' check (status in
    ('invited', 'applied', 'accepted', 'waitlist', 'declined', 'withdrawn', 'rejected')),
  unique (event_id, id),
  unique (event_id, user_id),
  foreign key (event_id, primary_team_id) references staff.teams (event_id, id)
);

create table staff.skills (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references core.events on delete cascade,
  code text not null,
  name text not null,
  self_declared_counts boolean not null default false,
  unique (event_id, id),
  unique (event_id, code)
);

create table staff.staff_skills (
  event_id uuid not null,
  staff_id uuid not null,
  skill_id uuid not null,
  status text not null default 'self_declared'
    check (status in ('self_declared', 'verified', 'rejected', 'expired')),
  valid_until date,
  primary key (event_id, staff_id, skill_id),
  foreign key (event_id, staff_id) references staff.staff_members (event_id, id) on delete cascade,
  foreign key (event_id, skill_id) references staff.skills (event_id, id)
);

create table staff.schedule_settings (
  event_id uuid primary key references core.events on delete cascade,
  availability_deadline timestamptz,
  min_rest_minutes integer not null default 660 check (min_rest_minutes >= 0),
  ledger_retain_until date check (isfinite(ledger_retain_until))
);

create table staff.availability_blocks (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references core.events on delete cascade,
  label text not null,
  starts_at timestamptz not null,
  ends_at timestamptz not null,
  check (isfinite(starts_at) and isfinite(ends_at) and ends_at > starts_at),
  unique (event_id, id)
);

-- Blocksvar följer blockets tider. Fria intervall har egna tider.
create table staff.availability_windows (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null,
  staff_id uuid not null,
  block_id uuid,
  starts_at timestamptz,
  ends_at timestamptz,
  level text not null check (level in ('preferred', 'available', 'if_needed', 'unavailable')),
  updated_at timestamptz not null default now(),
  late boolean not null default false,
  check (
    (block_id is not null and starts_at is null and ends_at is null)
    or (block_id is null and starts_at is not null and ends_at is not null
        and isfinite(starts_at) and isfinite(ends_at) and ends_at > starts_at)
  ),
  unique (staff_id, block_id),
  foreign key (event_id, staff_id) references staff.staff_members (event_id, id) on delete cascade,
  foreign key (event_id, block_id) references staff.availability_blocks (event_id, id) on delete cascade
);
create index availability_staff on staff.availability_windows (event_id, staff_id);

create table staff.shifts (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references core.events on delete cascade,
  position_id uuid not null,
  site_id uuid not null,
  starts_at timestamptz not null,
  ends_at timestamptz not null,
  min_count integer not null default 1,
  understaffed_reason text check (btrim(understaffed_reason) <> ''),
  target_count integer not null default 1,
  max_count integer,
  reserve_count integer not null default 0,
  priority smallint not null default 3 check (priority between 1 and 5),
  check (isfinite(starts_at) and isfinite(ends_at) and ends_at > starts_at),
  check (min_count >= 0 and target_count >= min_count and (max_count is null or max_count >= target_count)
         and reserve_count >= 0),
  unique (event_id, id),
  foreign key (event_id, position_id) references staff.staff_positions (event_id, id),
  foreign key (event_id, site_id) references staff.work_sites (event_id, id)
);
create index shifts_event_time on staff.shifts (event_id, starts_at);

create table staff.shift_skill_requirements (
  event_id uuid not null,
  shift_id uuid not null,
  skill_id uuid not null,
  min_count integer not null default 1 check (min_count > 0),
  primary key (event_id, shift_id, skill_id),
  foreign key (event_id, shift_id) references staff.shifts (event_id, id) on delete cascade,
  foreign key (event_id, skill_id) references staff.skills (event_id, id)
);

-- Arbetskopian är ett utkast även efter publicering.
create table staff.shift_assignments (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null,
  shift_id uuid not null,
  staff_id uuid not null,
  role text not null default 'primary' check (role in ('primary', 'reserve')),
  override_reason text check (btrim(override_reason) <> ''),
  unique (event_id, shift_id, staff_id),
  foreign key (event_id, shift_id) references staff.shifts (event_id, id) on delete cascade,
  foreign key (event_id, staff_id) references staff.staff_members (event_id, id)
);
create index shift_assignments_staff on staff.shift_assignments (event_id, staff_id);

create table staff.schedule_publications (
  event_id uuid not null references core.events on delete cascade,
  version integer not null check (version > 0),
  published_at timestamptz not null default clock_timestamp(),
  published_by uuid default auth.uid() references core.profiles on delete set null,
  primary key (event_id, version)
);

-- Snapshoten ändras inte när ett pass i arbetskopian flyttas eller tas bort.
create table staff.published_assignments (
  event_id uuid not null,
  version integer not null,
  assignment_id uuid not null,
  staff_id uuid not null,
  shift_id uuid not null,
  role text not null check (role in ('primary', 'reserve')),
  starts_at timestamptz not null,
  ends_at timestamptz not null,
  team_name text not null,
  position_name text not null,
  site_id uuid not null,
  site_name text not null,
  site_address text,
  primary key (event_id, version, assignment_id),
  foreign key (event_id, version) references staff.schedule_publications on delete cascade
);
create index published_assignments_staff on staff.published_assignments (event_id, version, staff_id);

create table staff.assignment_confirmations (
  event_id uuid not null,
  version integer not null,
  assignment_id uuid not null,
  confirmed_at timestamptz not null default clock_timestamp(),
  primary key (event_id, version, assignment_id),
  foreign key (event_id, version, assignment_id) references staff.published_assignments on delete cascade
);

-- En skrivning till låsraden serialiserar arbetskopian och publiceringen per event.
-- Vid repeatable read får en konkurrerande transaktion göra om sitt försök.
create table staff.schedule_locks (
  event_id uuid primary key references core.events on delete cascade,
  revision bigint not null default 1
);

create function staff.lock_event(p_event_id uuid)
returns void language sql security definer set search_path = '' as $$
  insert into staff.schedule_locks as l (event_id) values (p_event_id)
  on conflict (event_id) do update set revision = l.revision + 1;
$$;

create function staff.lock_event_write()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'UPDATE' and new.event_id <> old.event_id then
    raise exception 'En rad kan inte flyttas till ett annat event' using errcode = '23514';
  end if;
  -- Vid en FK-kaskad från core.events kan eventet redan vara borttaget.
  if tg_op = 'DELETE' then
    if exists (select 1 from core.events where id = old.event_id) then
      perform staff.lock_event(old.event_id);
    end if;
    return old;
  end if;
  perform staff.lock_event(new.event_id);
  return new;
end;
$$;

create function staff.owns_staff(p_event_id uuid, p_staff_id uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from staff.staff_members m
    join core.profiles p on p.id = m.user_id and p.active
    where m.event_id = p_event_id and m.id = p_staff_id and m.user_id = (select auth.uid())
  );
$$;

create function staff.has_staff_profile(p_event_id uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from staff.staff_members m
    join core.profiles p on p.id = m.user_id and p.active
    where m.event_id = p_event_id and m.user_id = (select auth.uid())
  );
$$;

create function staff.is_latest_schedule(p_event_id uuid, p_version integer)
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce(p_version = max(version), false)
    and (staff.has_staff_profile(p_event_id) or core.has_permission('staff.manage', p_event_id))
  from staff.schedule_publications where event_id = p_event_id;
$$;

create function staff.stamp_availability()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  new.updated_at := clock_timestamp();
  new.late := coalesce(new.updated_at > (
    select availability_deadline from staff.schedule_settings where event_id = new.event_id
  ), false);
  return new;
end;
$$;

create trigger availability_stamp before insert or update on staff.availability_windows
  for each row execute function staff.stamp_availability();

-- H_AVAIL kräver full täckning av positiva fönster efter deadline.
-- Före en angiven deadline är obesvarad tid en varning. Nekad tid blockerar alltid.
create function staff.validate_assignment(
  p_staff_id uuid, p_shift_id uuid, p_role text default 'primary'
)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_shift staff.shifts;
  v_member staff.staff_members;
  v_settings staff.schedule_settings;
  v_period tstzrange;
  v_rest interval;
  v_positive tstzmultirange;
  v_negative boolean;
  v_if_needed boolean;
  v_min_age integer;
  v_shift_day date;
  v_hard text[] := '{}';
  v_soft text[] := '{}';
begin
  select * into v_shift from staff.shifts where id = p_shift_id;
  if not found or not (select core.has_permission('staff.manage', v_shift.event_id)) then
    raise exception 'Passet är inte tillgängligt' using errcode = '42501';
  end if;
  if p_role is null or p_role not in ('primary', 'reserve') then
    raise exception 'Ogiltig tilldelningsroll' using errcode = '22023';
  end if;

  select * into v_member from staff.staff_members
  where event_id = v_shift.event_id and id = p_staff_id;
  if not found or v_member.status <> 'accepted' then
    return jsonb_build_object('hard', array['H_TEAMREQ'], 'soft', v_soft);
  end if;

  select * into v_settings from staff.schedule_settings where event_id = v_shift.event_id;
  select min_age into v_min_age from staff.staff_positions
  where event_id = v_shift.event_id and id = v_shift.position_id;
  v_shift_day := (v_shift.starts_at at time zone 'Europe/Stockholm')::date;
  if v_min_age > 0 and (v_member.birth_date is null
       or extract(year from age(v_shift_day, v_member.birth_date)) < v_min_age) then
    v_hard := array_append(v_hard, 'H_AGE');
  end if;

  v_period := tstzrange(v_shift.starts_at, v_shift.ends_at, '[)');
  v_rest := make_interval(mins => coalesce(v_settings.min_rest_minutes, 660));

  select range_agg(w.period) filter (where w.level <> 'unavailable'),
         bool_or(w.level = 'unavailable' and w.period && v_period),
         bool_or(w.level = 'if_needed' and w.period && v_period)
  into v_positive, v_negative, v_if_needed
  from (
    select tstzrange(coalesce(a.starts_at, b.starts_at), coalesce(a.ends_at, b.ends_at), '[)') as period,
           a.level
    from staff.availability_windows a
    left join staff.availability_blocks b on b.event_id = a.event_id and b.id = a.block_id
    where a.event_id = v_shift.event_id and a.staff_id = p_staff_id
  ) w;

  if v_negative or (now() >= coalesce(v_settings.availability_deadline, '-infinity'::timestamptz) and not coalesce(v_positive @> v_period, false)) then
    v_hard := array_append(v_hard, 'H_AVAIL');
  elsif not coalesce(v_positive @> v_period, false) or v_if_needed then
    v_soft := array_append(v_soft, 'S_PREF');
  end if;

  if p_role = 'primary' then
    if exists (
      select 1 from staff.shift_assignments a
      join staff.shifts s on s.event_id = a.event_id and s.id = a.shift_id
      where a.event_id = v_shift.event_id and a.staff_id = p_staff_id and a.role = 'primary'
        and s.id <> p_shift_id and tstzrange(s.starts_at, s.ends_at, '[)') && v_period
    ) then
      v_hard := array_append(v_hard, 'H_OVERLAP');
    end if;
    if exists (
      select 1 from staff.shift_assignments a
      join staff.shifts s on s.event_id = a.event_id and s.id = a.shift_id
      where a.event_id = v_shift.event_id and a.staff_id = p_staff_id and a.role = 'primary'
        and s.id <> p_shift_id and (
          (s.ends_at <= v_shift.starts_at and v_shift.starts_at - s.ends_at < v_rest)
          or (v_shift.ends_at <= s.starts_at and s.starts_at - v_shift.ends_at < v_rest)
        )
    ) then
      v_hard := array_append(v_hard, 'H_REST');
    end if;
  end if;

  if (
    select count(*) from staff.shift_assignments a
    where a.event_id = v_shift.event_id and a.shift_id = p_shift_id
      and a.staff_id <> p_staff_id and a.role = p_role
  ) >= (case when p_role = 'reserve' then v_shift.reserve_count else v_shift.max_count end) then
    v_hard := array_append(v_hard, 'H_MAXCOUNT');
  end if;
  return jsonb_build_object('hard', v_hard, 'soft', v_soft);
end;
$$;

create function staff.check_assignment()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_hard jsonb;
begin
  v_hard := staff.validate_assignment(new.staff_id, new.shift_id, new.role) -> 'hard';
  if v_hard ?| array['H_OVERLAP', 'H_TEAMREQ']
     or (v_hard <> '[]'::jsonb and new.override_reason is null) then
    raise exception 'Tilldelningen bryter mot %', v_hard using errcode = '23514';
  end if;
  return null;
end;
$$;

create trigger assignments_validate after insert or update on staff.shift_assignments
  for each row execute function staff.check_assignment();

create function staff.publish_schedule(p_event_id uuid)
returns integer language plpgsql security definer set search_path = '' as $$
declare
  v_version integer;
  v_assignment staff.shift_assignments;
  v_hard jsonb;
begin
  if not (select core.has_permission('staff.manage', p_event_id)) then
    raise exception 'Behörighet att publicera schema saknas' using errcode = '42501';
  end if;
  perform staff.lock_event(p_event_id);
  for v_assignment in select * from staff.shift_assignments where event_id = p_event_id loop
    v_hard := staff.validate_assignment(v_assignment.staff_id, v_assignment.shift_id, v_assignment.role) -> 'hard';
    if v_hard ?| array['H_OVERLAP', 'H_TEAMREQ']
       or (v_hard <> '[]'::jsonb and v_assignment.override_reason is null) then
      raise exception 'Tilldelning % bryter mot %', v_assignment.id, v_hard using errcode = '23514';
    end if;
  end loop;

  if exists (
    select 1 from staff.shifts s
    where s.event_id = p_event_id and s.understaffed_reason is null and s.min_count > (
      select count(*) from staff.shift_assignments a
      where a.event_id = s.event_id and a.shift_id = s.id and a.role = 'primary'
    )
  ) then
    raise exception 'Schemat innehåller pass under minimibemanningen (H_MINCOUNT)' using errcode = '23514';
  end if;

  -- Kompetenskrav avser bemanningen som helhet, även när ett pass saknar tilldelningar.
  if exists (
    select 1 from staff.shift_skill_requirements r
    join staff.shifts s on s.event_id = r.event_id and s.id = r.shift_id
    join staff.skills k on k.event_id = r.event_id and k.id = r.skill_id
    where r.event_id = p_event_id and r.min_count > (
      select count(*) from staff.shift_assignments a
      join staff.staff_skills sk on sk.event_id = a.event_id and sk.staff_id = a.staff_id and sk.skill_id = r.skill_id
      where a.event_id = r.event_id and a.shift_id = r.shift_id and a.role = 'primary'
        and (sk.status = 'verified' or (sk.status = 'self_declared' and k.self_declared_counts))
        and (sk.valid_until is null or sk.valid_until >=
          ((s.ends_at - interval '1 microsecond') at time zone 'Europe/Stockholm')::date)
    )
  ) then
    raise exception 'Schemat saknar obligatorisk kompetens (H_SKILL)' using errcode = '23514';
  end if;

  select coalesce(max(version), 0) + 1 into v_version
  from staff.schedule_publications where event_id = p_event_id;

  insert into staff.schedule_publications (event_id, version) values (p_event_id, v_version);

  insert into staff.published_assignments (
    event_id, version, assignment_id, staff_id, shift_id, role, starts_at, ends_at,
    team_name, position_name, site_id, site_name, site_address
  )
  select a.event_id, v_version, a.id, a.staff_id, a.shift_id, a.role, s.starts_at, s.ends_at,
         t.name, p.name, w.id, w.name, w.address
  from staff.shift_assignments a
  join staff.shifts s on s.event_id = a.event_id and s.id = a.shift_id
  join staff.staff_positions p on p.event_id = s.event_id and p.id = s.position_id
  join staff.teams t on t.event_id = p.event_id and t.id = p.team_id
  join staff.work_sites w on w.event_id = s.event_id and w.id = s.site_id
  where a.event_id = p_event_id;

  return v_version;
end;
$$;

create function staff.confirm_assignment(p_event_id uuid, p_version integer, p_assignment_id uuid)
returns timestamptz language plpgsql security definer set search_path = '' as $$
declare
  v_confirmed_at timestamptz;
begin
  if not staff.has_staff_profile(p_event_id) then
    raise exception 'Passet kan inte bekräftas' using errcode = '42501';
  end if;
  perform staff.lock_event(p_event_id);
  if not staff.is_latest_schedule(p_event_id, p_version) or not exists (
    select 1 from staff.published_assignments a
    where a.event_id = p_event_id and a.version = p_version and a.assignment_id = p_assignment_id
      and staff.owns_staff(a.event_id, a.staff_id)
  ) then
    raise exception 'Passet kan inte bekräftas' using errcode = '42501';
  end if;

  insert into staff.assignment_confirmations (event_id, version, assignment_id)
  values (p_event_id, p_version, p_assignment_id)
  on conflict (event_id, version, assignment_id) do nothing;

  select confirmed_at into v_confirmed_at from staff.assignment_confirmations
  where event_id = p_event_id and version = p_version and assignment_id = p_assignment_id;
  return v_confirmed_at;
end;
$$;

create view staff.my_schedule with (security_invoker = true) as
select a.event_id, a.version, a.assignment_id, a.shift_id, a.role, a.starts_at, a.ends_at,
       a.team_name, a.position_name, a.site_id, a.site_name, a.site_address, c.confirmed_at
from staff.published_assignments a
left join staff.assignment_confirmations c using (event_id, version, assignment_id)
where staff.owns_staff(a.event_id, a.staff_id) and staff.is_latest_schedule(a.event_id, a.version);

comment on view staff.my_schedule is
  'Mitt schema. Senaste publicerade version per event för det inloggade kontot.';

-- Liggaren behåller uppgifterna även om en schemarad eller funktionärsprofil tas bort.
create table staff.attendance_events (
  id uuid primary key,
  event_id uuid not null references core.events on delete restrict,
  staff_id uuid not null,
  staff_name text not null,
  site_id uuid not null,
  site_name text not null,
  site_address text,
  kind text not null check (kind in ('in', 'out')),
  occurred_at timestamptz not null,
  recorded_by uuid not null,
  retain_until date not null
);
create index attendance_staff_time on staff.attendance_events (event_id, staff_id, occurred_at desc);
create index attendance_retention on staff.attendance_events (retain_until);

create table staff.ledger_archives (
  event_id uuid primary key references core.events on delete restrict,
  archived_at timestamptz not null default clock_timestamp(),
  archived_by uuid not null
);

create function staff.deny_ledger_mutation()
returns trigger language plpgsql set search_path = '' as $$
begin
  raise exception 'Personalliggaren är skrivskyddad för ändring och borttagning' using errcode = '55000';
end;
$$;

create trigger attendance_immutable before update or delete on staff.attendance_events
  for each row execute function staff.deny_ledger_mutation();
create trigger attendance_no_truncate before truncate on staff.attendance_events
  for each statement execute function staff.deny_ledger_mutation();
create trigger archive_immutable before update or delete on staff.ledger_archives
  for each row execute function staff.deny_ledger_mutation();
create trigger archive_no_truncate before truncate on staff.ledger_archives
  for each statement execute function staff.deny_ledger_mutation();

create function staff.record_attendance(
  p_id uuid, p_event_id uuid, p_staff_id uuid, p_site_id uuid, p_kind text
)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  v_actor uuid := auth.uid();
  v_operator boolean := core.has_permission('staff.ledger.write', p_event_id);
  v_existing staff.attendance_events;
  v_previous staff.attendance_events;
  v_member staff.staff_members;
  v_site staff.work_sites;
  v_time timestamptz;
  v_retain_until date;
begin
  if v_actor is null or not (
    v_operator or (staff.owns_staff(p_event_id, p_staff_id)
      and core.has_permission('staff.ledger.checkin', p_event_id))
  ) then
    raise exception 'Behörighet att stämpla saknas' using errcode = '42501';
  end if;
  if p_id is null or p_kind is null or p_kind not in ('in', 'out') then
    raise exception 'Stämplingen måste ha ett id och typen in eller out' using errcode = '22023';
  end if;
  perform staff.lock_event(p_event_id);

  select * into v_existing from staff.attendance_events where id = p_id;
  if found then
    if row(v_existing.event_id, v_existing.staff_id, v_existing.site_id, v_existing.kind, v_existing.recorded_by)
       is not distinct from row(p_event_id, p_staff_id, p_site_id, p_kind, v_actor) then
      return p_id;
    end if;
    raise exception 'Stämplingen kunde inte sparas' using errcode = '23505';
  end if;

  if exists (select 1 from staff.ledger_archives where event_id = p_event_id) then
    raise exception 'Personalliggaren är arkiverad' using errcode = '55000';
  end if;

  select * into v_previous from staff.attendance_events
  where event_id = p_event_id and staff_id = p_staff_id order by occurred_at desc limit 1;
  v_time := greatest(clock_timestamp(), v_previous.occurred_at + interval '1 microsecond');

  if p_kind = 'out' then
    if v_previous.kind is distinct from 'in' or v_previous.site_id is distinct from p_site_id then
      raise exception 'En öppen instämpling på platsen krävs' using errcode = '23514';
    end if;
    insert into staff.attendance_events (
      id, event_id, staff_id, staff_name, site_id, site_name, site_address, kind, occurred_at, recorded_by, retain_until
    ) values (
      p_id, p_event_id, p_staff_id, v_previous.staff_name, p_site_id, v_previous.site_name,
      v_previous.site_address, p_kind, v_time, v_actor, v_previous.retain_until
    );
  else
    if v_previous.kind = 'in' then
      raise exception 'Funktionären är redan instämplad' using errcode = '23514';
    end if;
    select * into v_member from staff.staff_members where event_id = p_event_id and id = p_staff_id;
    select * into v_site from staff.work_sites where event_id = p_event_id and id = p_site_id;
    if v_member.id is null or not coalesce(v_site.requires_ledger, false) then
      raise exception 'Funktionären eller arbetsplatsen är ogiltig' using errcode = '23514';
    end if;
    if not v_operator and (v_member.status <> 'accepted' or not exists (
      select 1 from staff.published_assignments a
      where a.event_id = p_event_id and a.staff_id = p_staff_id and a.site_id = p_site_id
        and a.role = 'primary' and staff.is_latest_schedule(a.event_id, a.version)
        and a.starts_at <= v_time and v_time < a.ends_at
    )) then
      raise exception 'Självstämpling kräver ett pågående publicerat pass på platsen' using errcode = '42501';
    end if;

    select ledger_retain_until into v_retain_until from staff.schedule_settings where event_id = p_event_id;
    if v_retain_until is null or v_retain_until < (v_time at time zone 'Europe/Stockholm')::date then
      raise exception 'Ange ett giltigt gallringsdatum för personalliggaren' using errcode = '23514';
    end if;
    insert into staff.attendance_events (
      id, event_id, staff_id, staff_name, site_id, site_name, site_address, kind, occurred_at, recorded_by, retain_until
    ) values (
      p_id, p_event_id, p_staff_id, v_member.full_name, p_site_id, v_site.name, v_site.address,
      p_kind, v_time, v_actor, v_retain_until
    );
  end if;
  return p_id;
end;
$$;

create function staff.archive_ledger(p_event_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is null or not core.has_permission('staff.ledger.archive', p_event_id) then
    raise exception 'Behörighet att arkivera personalliggaren saknas' using errcode = '42501';
  end if;
  perform staff.lock_event(p_event_id);
  if exists (
    select 1
    from (
      select distinct on (staff_id) kind
      from staff.attendance_events where event_id = p_event_id
      order by staff_id, occurred_at desc
    ) latest where kind = 'in'
  ) then
    raise exception 'Stäng öppna instämplingar före arkivering' using errcode = '23514';
  end if;
  insert into staff.ledger_archives (event_id, archived_by) values (p_event_id, auth.uid())
  on conflict (event_id) do nothing;
end;
$$;

-- Arbetskopian är bara åtkomlig för bemanningsansvariga inom det aktuella eventet.
do $$
declare
  v_table text;
begin
  foreach v_table in array array[
    'teams', 'work_sites', 'staff_positions', 'staff_members', 'skills', 'staff_skills',
    'schedule_settings', 'availability_blocks', 'availability_windows', 'shifts',
    'shift_skill_requirements', 'shift_assignments'
  ] loop
    execute format('alter table staff.%I enable row level security', v_table);
    execute format('revoke all on staff.%I from public, anon, authenticated', v_table);
    execute format('grant select, insert, update, delete on staff.%I to authenticated', v_table);
    execute format(
      'create policy manage on staff.%I for all to authenticated
       using ((select core.has_permission(''staff.manage'', event_id)))
       with check ((select core.has_permission(''staff.manage'', event_id)))', v_table
    );
    execute format(
      'create trigger aa_lock_event after insert or update or delete on staff.%I
       for each row execute function staff.lock_event_write()', v_table
    );
  end loop;

  foreach v_table in array array[
    'schedule_locks', 'schedule_publications', 'published_assignments', 'assignment_confirmations',
    'attendance_events', 'ledger_archives'
  ] loop
    execute format('alter table staff.%I enable row level security', v_table);
    execute format('revoke all on staff.%I from public, anon, authenticated', v_table);
  end loop;
end;
$$;

create policy blocks_for_members on staff.availability_blocks for select to authenticated
  using (staff.has_staff_profile(event_id));

create policy own_availability on staff.availability_windows for all to authenticated
  using (staff.owns_staff(event_id, staff_id))
  with check (staff.owns_staff(event_id, staff_id));

create policy publications_for_managers on staff.schedule_publications for select to authenticated
  using ((select core.has_permission('staff.manage', event_id)));
create policy snapshots_for_managers on staff.published_assignments for select to authenticated
  using ((select core.has_permission('staff.manage', event_id)));
create policy own_current_snapshot on staff.published_assignments for select to authenticated
  using (staff.owns_staff(event_id, staff_id) and staff.is_latest_schedule(event_id, version));

create policy confirmations_for_snapshot_readers on staff.assignment_confirmations for select to authenticated
  using (exists (
    select 1 from staff.published_assignments a
    where a.event_id = assignment_confirmations.event_id and a.version = assignment_confirmations.version
      and a.assignment_id = assignment_confirmations.assignment_id
  ));

create policy archive_for_ledger_roles on staff.ledger_archives for select to authenticated
  using ((select core.has_permission('staff.ledger.read', event_id))
      or (select core.has_permission('staff.ledger.archive', event_id)));
create policy read_ledger on staff.attendance_events for select to authenticated
  using (
    (select core.has_permission('staff.ledger.archive', event_id))
    or (
      (select core.has_permission('staff.ledger.read', event_id))
      and not exists (select 1 from staff.ledger_archives a where a.event_id = attendance_events.event_id)
    )
  );

revoke all on staff.my_schedule from public, anon, authenticated;
grant select on staff.schedule_publications, staff.published_assignments, staff.assignment_confirmations,
  staff.my_schedule, staff.attendance_events, staff.ledger_archives to authenticated;

-- Grundmigrationens provisoriska liggare stängs för API-klienter.
revoke select, insert, update, delete on staff.ledger_entries from authenticated;
revoke insert (event_id, person_id, location_id, position_name, check_in_at, check_out_at, source, device_id, note),
  update (check_out_at, note) on staff.ledger_entries from authenticated;
drop policy ledger_select on staff.ledger_entries;
drop policy ledger_insert on staff.ledger_entries;
drop policy ledger_update on staff.ledger_entries;

select audit.attach('staff.availability_windows');
select audit.attach('staff.shifts');
select audit.attach('staff.shift_assignments');
select audit.attach('staff.schedule_publications');

revoke execute on function staff.lock_event(uuid), staff.lock_event_write(), staff.owns_staff(uuid, uuid),
  staff.has_staff_profile(uuid), staff.is_latest_schedule(uuid, integer), staff.stamp_availability(),
  staff.validate_assignment(uuid, uuid, text), staff.check_assignment(), staff.publish_schedule(uuid),
  staff.confirm_assignment(uuid, integer, uuid), staff.deny_ledger_mutation(),
  staff.record_attendance(uuid, uuid, uuid, uuid, text), staff.archive_ledger(uuid)
  from public, anon, authenticated;
grant execute on function staff.owns_staff(uuid, uuid), staff.has_staff_profile(uuid),
  staff.is_latest_schedule(uuid, integer), staff.validate_assignment(uuid, uuid, text),
  staff.publish_schedule(uuid), staff.confirm_assignment(uuid, integer, uuid), staff.record_attendance(uuid, uuid, uuid, uuid, text),
  staff.archive_ledger(uuid) to authenticated;

notify pgrst, 'reload schema';
commit;
