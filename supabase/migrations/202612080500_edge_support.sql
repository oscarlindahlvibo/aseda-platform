-- Edge-RPC:er exponeras i core men kan ENDAST anropas av service_role.
-- private förblir utanför PostgREST. Inga PIN/hashar exponeras för klienter.
alter table private.pin_credentials add column event_id uuid references core.events(id) on delete cascade;
create table private.edge_pin_attempts (
  attempt_id bigint primary key references private.auth_attempts(id) on delete cascade,
  device_id uuid not null references core.devices(id) on delete cascade,
  person_id uuid references core.persons(id) on delete cascade,
  event_id uuid not null references core.events(id) on delete cascade,
  credential_hash text,
  created_at timestamptz not null default clock_timestamp(),
  finished boolean not null default false
);
alter table private.edge_pin_attempts enable row level security;
revoke all on private.edge_pin_attempts from public, anon, authenticated;
create index edge_pin_pending on private.edge_pin_attempts(person_id, created_at) where not finished;

create function core.edge_pin_begin(p_device_hash text, p_event uuid, p_code text, p_ip inet)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare d core.devices; c private.pin_credentials; v_attempt bigint; v_now timestamptz := clock_timestamp();
begin
  if p_device_hash is null or p_device_hash !~ '^[a-f0-9]{64}$' or p_ip is null
    or p_code is null or p_code !~ '^[A-Z0-9]{6}$' then return null; end if;
  -- Gemensamt lås per IP, sedan enhet, sedan person: även parallella anrop reserverar budget.
  perform pg_advisory_xact_lock(hashtextextended('pin-ip:' || host(p_ip), 0));
  if (select count(*) from private.auth_attempts where kind = 'pin' and ip = p_ip
    and not success and logged_at > v_now - interval '1 hour') >= 30 then return null; end if;
  select * into d from core.devices where secret_hash = p_device_hash and event_id = p_event
    and kind = 'staff_tablet' and enrolled_at is not null and revoked_at is null for update;
  if not found then
    insert into private.auth_attempts(kind, subject, ip, success) values ('pin', 'unknown-device', p_ip, false);
    return null;
  end if;
  if (select count(*) from private.auth_attempts where kind = 'pin' and subject = d.id::text
    and not success and logged_at > v_now - interval '10 minutes') >= 10 then return null; end if;
  insert into private.auth_attempts(kind, subject, ip, success) values ('pin', d.id::text, p_ip, false) returning id into v_attempt;
  select pc.* into c from private.pin_credentials pc join core.persons p on p.id = pc.person_id
    join core.profiles pr on pr.id = p.profile_id
    where pc.login_code = p_code and pc.event_id = p_event and p.active and pr.active and pr.kind = 'staff'
    for update of pc;
  if not found or c.locked_until > v_now then return null; end if;
  if (select count(*) from private.edge_pin_attempts where person_id = c.person_id and not finished
    and created_at > v_now - interval '2 minutes') >= 5 then return null; end if;
  insert into private.edge_pin_attempts(attempt_id, device_id, person_id, event_id, credential_hash)
    values (v_attempt, d.id, c.person_id, p_event, c.pin_hash);
  update core.devices set last_seen_at = v_now where id = d.id;
  return jsonb_build_object('attempt_id', v_attempt, 'pin_hash', c.pin_hash);
end $$;

create function core.edge_pin_finish(p_attempt bigint, p_ok boolean)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare a private.edge_pin_attempts; c private.pin_credentials; v_profile uuid; v_now timestamptz := clock_timestamp();
begin
  select * into a from private.edge_pin_attempts where attempt_id = p_attempt for update;
  if not found or a.finished or a.created_at < v_now - interval '2 minutes' then return null; end if;
  update private.edge_pin_attempts set finished = true where attempt_id = p_attempt;
  select * into c from private.pin_credentials where person_id = a.person_id for update;
  if not found or c.pin_hash <> a.credential_hash or c.event_id <> a.event_id or c.locked_until > v_now then return null; end if;
  if not coalesce(p_ok, false) then
    update private.pin_credentials set
      failed_count = case when locked_until <= v_now then 1 else failed_count + 1 end,
      locked_until = case when (case when locked_until <= v_now then 1 else failed_count + 1 end) >= 5
        then v_now + interval '15 minutes' else null end where person_id = c.person_id;
    return null;
  end if;
  select p.profile_id into v_profile from core.persons p join core.profiles pr on pr.id = p.profile_id
    where p.id = c.person_id and p.active and pr.active and pr.kind = 'staff';
  if v_profile is null or not exists (select 1 from core.devices where id = a.device_id
    and revoked_at is null and event_id = a.event_id and kind = 'staff_tablet') then return null; end if;
  update private.pin_credentials set failed_count = 0, locked_until = null, last_ok_at = v_now where person_id = c.person_id;
  update private.auth_attempts set success = true where id = p_attempt;
  insert into audit.log(actor_id, actor_kind, action, schema_name, table_name, row_id, event_id, changed_keys)
    values(v_profile, 'system', 'update', 'private', 'auth_attempts', p_attempt::text, a.event_id, array['success']);
  return jsonb_build_object('person_id', c.person_id, 'profile_id', v_profile);
end $$;

-- Operatören provisionerar skuggkontot via Auth Admin API före denna RPC.
-- Befintliga bcrypt-uppgifter måste roteras, ingen tyst återgång till den äldre verifieraren.
create function core.edge_pin_set(p_person uuid, p_event uuid, p_code text, p_hash text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if p_event is null or p_hash is null or p_hash !~ '^scrypt\$32768\$8\$1\$[a-f0-9]{32}\$[a-f0-9]{64}$'
    or p_code is null or p_code !~ '^[A-Z0-9]{6}$' then raise exception 'Ogiltiga PIN-uppgifter'; end if;
  if not exists (select 1 from core.persons p join core.profiles pr on pr.id = p.profile_id
    where p.id = p_person and pr.kind = 'staff' and pr.active and p.active) then raise exception 'Skuggkonto saknas'; end if;
  insert into private.pin_credentials(person_id,event_id,login_code,pin_hash)
    values(p_person,p_event,p_code,p_hash)
    on conflict(person_id) do update set event_id=excluded.event_id,login_code=excluded.login_code,
      pin_hash=excluded.pin_hash,failed_count=0,locked_until=null,rotated_at=clock_timestamp();
end $$;
revoke all on function core.edge_pin_begin(text,uuid,text,inet), core.edge_pin_finish(bigint,boolean),
  core.edge_pin_set(uuid,uuid,text,text) from public, anon, authenticated;
grant execute on function core.edge_pin_begin(text,uuid,text,inet), core.edge_pin_finish(bigint,boolean),
  core.edge_pin_set(uuid,uuid,text,text) to service_role;

-- Behåll befintliga UUID-sökvägar, tillåt även innehållsadresserade rastervarianter.
alter table sponsor.sponsor_logo_versions add column public_sha256 text check (public_sha256 ~ '^[a-f0-9]{64}$');
do $$ declare c record; begin
  for c in select conname from pg_constraint where conrelid = 'sponsor.sponsor_logo_versions'::regclass
    and contype = 'c' and pg_get_constraintdef(oid) like '%public_path IS NULL%'
  loop execute format('alter table sponsor.sponsor_logo_versions drop constraint %I', c.conname); end loop;
end $$;
alter table sponsor.sponsor_logo_versions add constraint edge_logo_public_path check (
  public_path is null or (public_mime is not null and public_path = 'events/' || event_id || '/sponsors/' || sponsorship_id || '/' || id ||
    case when public_sha256 is not null then '-' || public_sha256 else '' end ||
    case public_mime when 'image/png' then '.png' when 'image/webp' then '.webp' end)
);
grant update (public_sha256) on sponsor.sponsor_logo_versions to service_role;
