-- Pretix äger biljettfakta. Worker-RPC:er tar emot normaliserade ögonblicksbilder.
create table ticketing.pretix_events (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references core.events(id) on delete cascade,
  label text not null,
  mode text not null default 'live' check (mode in ('live', 'test')),
  base_url text not null check (base_url ~ '^https://[^/@?#[:space:]]+(/[^@?#[:space:]]*)?$'),
  organizer_slug text not null,
  event_slug text not null,
  token_read_key text not null default 'PRETIX_TOKEN_READ',
  token_write_key text not null default 'PRETIX_TOKEN_WRITE',
  shop_url text check (shop_url ~ '^https://[^/@?#[:space:]]+(/[^@?#[:space:]]*)?$'),
  presale_start timestamptz,
  presale_end timestamptz,
  is_live boolean not null default false,
  testmode boolean not null default false,
  sync_enabled boolean not null default true,
  last_catalog_sync_at timestamptz,
  last_quota_sync_at timestamptz,
  unique (organizer_slug, event_slug),
  unique (id, event_id)
);
create index pretix_events_event on ticketing.pretix_events(event_id);

create table ticketing.pretix_items (
  pretix_event_id uuid not null references ticketing.pretix_events(id) on delete cascade,
  pretix_item_id bigint not null check (pretix_item_id > 0),
  name text not null,
  description text,
  category_name text,
  default_price numeric(12,2) not null check (default_price >= 0),
  currency text not null check (currency ~ '^[A-Z]{3}$'),
  tax_rate numeric(5,2),
  active boolean not null default true,
  admission boolean not null default false,
  require_voucher boolean not null default false,
  hidden boolean not null default false,
  available_from timestamptz,
  available_until timestamptz,
  max_per_order integer,
  sort_order integer not null default 0,
  role text not null default 'other' check (role in (
    'ticket_visitor','ticket_vehicle','ticket_staff','ticket_sponsor',
    'ticket_artist','ticket_press','addon','merch','other')),
  public_listed boolean not null default false,
  badge text,
  primary key (pretix_event_id, pretix_item_id)
);

create table ticketing.pretix_item_variations (
  pretix_event_id uuid not null,
  pretix_item_id bigint not null,
  pretix_variation_id bigint not null check (pretix_variation_id > 0),
  name text not null,
  price numeric(12,2) check (price >= 0),
  active boolean not null default true,
  primary key (pretix_event_id, pretix_variation_id),
  foreign key (pretix_event_id, pretix_item_id)
    references ticketing.pretix_items on delete cascade
);
create index pretix_variations_item on ticketing.pretix_item_variations(pretix_event_id, pretix_item_id);

create table ticketing.pretix_quotas (
  pretix_event_id uuid not null references ticketing.pretix_events(id) on delete cascade,
  pretix_quota_id bigint not null check (pretix_quota_id > 0),
  name text not null,
  size integer check (size >= 0),
  closed boolean not null default false,
  close_when_sold_out boolean not null default false,
  item_ids bigint[] not null default '{}',
  variation_ids bigint[] not null default '{}',
  available boolean,
  available_number integer check (available_number >= 0),
  paid_orders integer,
  pending_orders integer,
  cart_positions integer,
  blocking_vouchers integer,
  waiting_list integer,
  exited_orders integer,
  availability_synced_at timestamptz,
  primary key (pretix_event_id, pretix_quota_id)
);

create table ticketing.ticket_display_settings (
  pretix_event_id uuid primary key references ticketing.pretix_events(id) on delete cascade,
  few_left_absolute integer not null default 25 check (few_left_absolute >= 0),
  few_left_percent integer not null default 10 check (few_left_percent between 0 and 100),
  show_exact_remaining boolean not null default false,
  countdown_lead_hours integer not null default 72 check (countdown_lead_hours >= 0),
  exempt_truck_photo boolean not null default false,
  consent_text_version text
);

create table ticketing.pretix_orders (
  id uuid primary key default gen_random_uuid(),
  pretix_event_id uuid not null references ticketing.pretix_events(id) on delete cascade,
  pretix_order_id text not null check (pretix_order_id ~ '^[A-Z0-9]{1,32}$'),
  status_code text not null check (status_code in ('n','p','e','c')),
  testmode boolean not null default false,
  currency text not null check (currency ~ '^[A-Z]{3}$'),
  total numeric(12,2) not null,
  email text,
  email_normalized text generated always as (nullif(lower(btrim(email)), '')) stored,
  name text,
  sales_channel text,
  require_approval boolean not null default false,
  pretix_last_modified timestamptz not null,
  cancellation_date timestamptz,
  deleted_in_pretix_at timestamptz,
  anonymized_at timestamptz,
  unique (pretix_event_id, pretix_order_id),
  unique (id, pretix_event_id)
);
create index pretix_orders_buyer on ticketing.pretix_orders(email_normalized) where not testmode and anonymized_at is null;
create index pretix_orders_modified on ticketing.pretix_orders(pretix_event_id, pretix_last_modified);

create table ticketing.pretix_order_positions (
  id uuid primary key default gen_random_uuid(),
  pretix_event_id uuid not null,
  order_id uuid not null,
  pretix_position_id bigint not null check (pretix_position_id > 0),
  positionid integer not null check (positionid > 0),
  item_id bigint not null check (item_id > 0),
  variation_id bigint,
  price numeric(12,2) not null,
  canceled boolean not null default false,
  missing_in_pretix boolean not null default false,
  addon_to bigint,
  attendee_name text,
  attendee_email text,
  blocked boolean not null default false,
  valid_from timestamptz,
  valid_until timestamptz,
  checkins_synced_at timestamptz,
  first_checkin_at timestamptz,
  last_checkin_type text check (last_checkin_type in ('entry','exit')),
  checked_in boolean not null default false,
  unique (pretix_event_id, pretix_position_id),
  unique (id, pretix_event_id),
  foreign key (order_id, pretix_event_id) references ticketing.pretix_orders(id, pretix_event_id) on delete cascade
);
create index pretix_positions_order on ticketing.pretix_order_positions(order_id);
create index pretix_positions_attendee on ticketing.pretix_order_positions(lower(btrim(attendee_email)));

create table ticketing.pretix_position_answers (
  position_id uuid not null references ticketing.pretix_order_positions(id) on delete cascade,
  question_identifier text not null,
  answer text,
  option_identifiers text[] not null default '{}',
  primary key (position_id, question_identifier)
);
create table ticketing.pretix_question_allowlist (
  pretix_event_id uuid not null references ticketing.pretix_events(id) on delete cascade,
  question_identifier text not null,
  purpose text not null check (btrim(purpose) <> ''),
  primary key (pretix_event_id, question_identifier)
);

create table ticketing.pretix_payments (
  order_id uuid not null references ticketing.pretix_orders(id) on delete cascade,
  pretix_payment_id bigint not null,
  provider text,
  state text,
  amount numeric(12,2),
  created_at timestamptz,
  payment_date timestamptz,
  primary key (order_id, pretix_payment_id)
);
create table ticketing.pretix_refunds (
  order_id uuid not null references ticketing.pretix_orders(id) on delete cascade,
  pretix_refund_id bigint not null,
  provider text,
  state text,
  source text,
  amount numeric(12,2),
  created_at timestamptz,
  execution_date timestamptz,
  primary key (order_id, pretix_refund_id)
);

create table ticketing.pretix_checkin_lists (
  pretix_event_id uuid not null references ticketing.pretix_events(id) on delete cascade,
  pretix_list_id bigint not null,
  name text not null,
  all_products boolean,
  include_pending boolean,
  allow_multiple_entries boolean,
  allow_entry_after_exit boolean,
  primary key (pretix_event_id, pretix_list_id)
);
create table ticketing.pretix_checkins (
  position_id uuid not null,
  pretix_event_id uuid not null,
  pretix_list_id bigint not null,
  type text not null check (type in ('entry','exit')),
  occurred_at timestamptz not null,
  gate text,
  device text,
  auto_checked_in boolean not null default false,
  primary key (position_id, pretix_list_id, type, occurred_at),
  foreign key (position_id, pretix_event_id) references ticketing.pretix_order_positions(id, pretix_event_id) on delete cascade
);
create index pretix_checkins_history on ticketing.pretix_checkins(pretix_event_id, occurred_at);
create table ticketing.checkin_stats_current (
  pretix_event_id uuid not null,
  pretix_list_id bigint not null,
  checkin_count integer not null check (checkin_count >= 0),
  position_count integer not null check (position_count >= 0),
  inside_count integer check (inside_count >= 0),
  per_item jsonb not null default '[]' check (jsonb_typeof(per_item) = 'array'),
  captured_at timestamptz not null,
  primary key (pretix_event_id, pretix_list_id),
  foreign key (pretix_event_id, pretix_list_id) references ticketing.pretix_checkin_lists on delete cascade
);

create table ticketing.pretix_vouchers (
  pretix_event_id uuid not null references ticketing.pretix_events(id) on delete cascade,
  pretix_voucher_id bigint not null,
  max_usages integer not null default 1,
  redeemed integer not null default 0,
  valid_until timestamptz,
  block_quota boolean,
  allow_ignore_quota boolean,
  price_mode text,
  value numeric(12,2),
  item_id bigint,
  variation_id bigint,
  quota_id bigint,
  tag text,
  primary key (pretix_event_id, pretix_voucher_id)
);

create table truck.trucks (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references core.events(id) on delete cascade,
  pretix_event_id uuid,
  position_id uuid unique,
  owner_id uuid references core.profiles(id) on delete set null,
  source text not null default 'manual' check (source in ('manual','pretix')),
  status text not null default 'incomplete'
    check (status in ('incomplete','pending_approval','approved','rejected','hidden')),
  is_public boolean not null default false,
  ticket_eligible boolean not null default false,
  overridden_fields text[] not null default '{}',
  company text,
  driver_name text,
  reg_number text,
  country text,
  city text,
  brand text,
  model text,
  year_model integer check (year_model >= 1900),
  engine_type text,
  engine_power text,
  body_type text,
  vehicle_height text,
  vehicle_length text,
  shirt_size text,
  category text,
  competition_class text,
  description text,
  instagram text,
  facebook text,
  website text,
  photographer text,
  truck_number text,
  area text,
  row text,
  spot text,
  public_consent boolean not null default false,
  public_registration boolean not null default false,
  consent_at timestamptz,
  consent_withdrawn_at timestamptz,
  consent_text_version text,
  moderation_note text,
  moderated_by uuid references core.profiles(id) on delete set null,
  moderated_at timestamptz,
  arrived_at timestamptz,
  anonymized_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  foreign key (pretix_event_id, event_id) references ticketing.pretix_events(id, event_id) on delete cascade,
  foreign key (position_id, pretix_event_id) references ticketing.pretix_order_positions(id, pretix_event_id) on delete cascade,
  check ((source = 'pretix') = (pretix_event_id is not null and position_id is not null)),
  check (source = 'pretix' or (pretix_event_id is null and position_id is null)),
  check (not is_public or (status = 'approved' and public_consent and anonymized_at is null
    and (source = 'manual' or ticket_eligible)))
);
create index trucks_owner on truck.trucks(owner_id);
create index trucks_moderation on truck.trucks(event_id, status, updated_at);
create trigger trucks_updated_at before update on truck.trucks
  for each row execute function core.set_updated_at();

create table truck.truck_images (
  id uuid primary key default gen_random_uuid(),
  truck_id uuid not null references truck.trucks(id) on delete cascade,
  public_url text not null check (public_url ~ '^https://[^/@?#[:space:]]+(/[^@?#[:space:]]*)?$'),
  is_main boolean not null default false,
  created_at timestamptz not null default now()
);
create index truck_images_truck on truck.truck_images(truck_id);
create unique index truck_images_main on truck.truck_images(truck_id) where is_main;

create table truck.truck_consents (
  id uuid primary key default gen_random_uuid(),
  truck_id uuid not null references truck.trucks(id) on delete cascade,
  scope text not null check (scope in ('public_profile','public_registration','photo_use')),
  granted boolean not null,
  at timestamptz not null default clock_timestamp(),
  source text not null check (source in ('pretix_answer','account','anonymization')),
  text_version text,
  check (not granted or nullif(btrim(text_version), '') is not null)
);
create index truck_consents_history on truck.truck_consents(truck_id, scope, at desc);

create table truck.truck_moderation_log (
  id uuid primary key default gen_random_uuid(),
  truck_id uuid not null references truck.trucks(id) on delete cascade,
  at timestamptz not null default now(),
  actor_user_id uuid references core.profiles(id) on delete set null,
  from_status text not null,
  to_status text not null,
  reason text
);
create index truck_moderation_history on truck.truck_moderation_log(truck_id, at desc);

-- E-post hämtas från Auth, där även bekräftelse och aktuell adress kontrolleras.
create function ticketing.verified_email()
returns text language sql stable security definer set search_path = '' as $$
  select nullif(lower(btrim(u.email)), '')
  from auth.users u join core.profiles p on p.id = u.id and p.active
  where u.id = (select auth.uid()) and u.email_confirmed_at is not null
$$;

create function private.owns_truck(p_id uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from truck.trucks t
    join core.profiles profile on profile.id = t.owner_id and profile.active
    left join ticketing.pretix_order_positions p on p.id = t.position_id
    left join ticketing.pretix_orders o on o.id = p.order_id
    where t.id = p_id and t.owner_id = (select auth.uid()) and t.anonymized_at is null
      and (t.source = 'manual' or (not o.testmode and o.anonymized_at is null
        and o.email_normalized = ticketing.verified_email()))
  )
$$;

create function private.truck_ready(p_truck truck.trucks)
returns boolean language sql stable set search_path = '' as $$
  select p_truck.anonymized_at is null and p_truck.public_consent
    and (p_truck.source = 'manual' or p_truck.ticket_eligible)
    and p_truck.company is not null and p_truck.driver_name is not null
    and p_truck.brand is not null and p_truck.model is not null and p_truck.reg_number is not null
    and (
      exists (select 1 from truck.truck_images i where i.truck_id = p_truck.id)
      or exists (select 1 from ticketing.ticket_display_settings s
        where s.pretix_event_id = p_truck.pretix_event_id and s.exempt_truck_photo)
    )
$$;

create function private.guard_truck_state()
returns trigger language plpgsql set search_path = '' as $$
begin
  if new.anonymized_at is not null
     or (new.source = 'pretix' and not new.ticket_eligible)
     or (tg_op = 'UPDATE' and old.public_consent and not new.public_consent) then
    new.status := 'hidden';
  elsif new.status in ('pending_approval', 'approved') and not private.truck_ready(new) then
    new.status := 'incomplete';
  end if;
  if new.status <> 'approved' then new.is_public := false; end if;
  return new;
end
$$;
create trigger trucks_guard_state before insert or update on truck.trucks
  for each row execute function private.guard_truck_state();

create function private.log_truck_status()
returns trigger language plpgsql set search_path = '' as $$
begin
  if new.status is distinct from old.status then
    insert into truck.truck_moderation_log (truck_id, actor_user_id, from_status, to_status, reason)
    values (new.id, auth.uid(), old.status, new.status,
      case when new.moderated_at is distinct from old.moderated_at then new.moderation_note end);
  end if;
  return null;
end
$$;
create trigger trucks_log_status after update on truck.trucks
  for each row execute function private.log_truck_status();

create function private.apply_truck_consent(
  p_id uuid, p_scope text, p_granted boolean, p_version text, p_source text
)
returns boolean language plpgsql set search_path = '' as $$
declare
  previous truck.truck_consents;
begin
  perform 1 from truck.trucks where id = p_id for update;
  select * into previous from truck.truck_consents
    where truck_id = p_id and scope = p_scope order by at desc, id desc limit 1;

  -- En aktiv ändring i kontot gäller även när ett gammalt Pretix-svar synkas om.
  if (p_source = 'pretix_answer' and previous.source in ('account', 'anonymization'))
     or (previous.granted = p_granted and previous.source = p_source
         and (not p_granted or p_source = 'pretix_answer' or previous.text_version = p_version))
     or (previous.id is null and not p_granted and p_source = 'pretix_answer')
     or (p_granted and nullif(btrim(p_version), '') is null) then
    return false;
  end if;

  insert into truck.truck_consents (truck_id, scope, granted, source, text_version)
  values (p_id, p_scope, p_granted, p_source, p_version);
  if p_scope = 'public_profile' then
    update truck.trucks
    set public_consent = p_granted, consent_text_version = p_version,
        consent_at = case when p_granted then clock_timestamp() else consent_at end,
        consent_withdrawn_at = case when p_granted then null else clock_timestamp() end,
        status = case when p_granted and status = 'hidden' and not public_consent
          then 'incomplete' else status end
    where id = p_id;
  elsif p_scope = 'public_registration' then
    update truck.trucks set public_registration = p_granted,
      status = case when p_granted and not public_registration and status = 'approved'
        then 'pending_approval' else status end
    where id = p_id;
  end if;
  return true;
end
$$;

create function private.refresh_truck_readiness(p_id uuid)
returns void language sql set search_path = '' as $$
  update truck.trucks t
  set status = case when private.truck_ready(t) then
    case when t.status = 'incomplete' then 'pending_approval' else t.status end
    else 'incomplete' end
  where t.id = p_id and t.status in ('incomplete', 'pending_approval', 'approved')
    and ((t.status = 'incomplete') = private.truck_ready(t))
$$;

create function private.refresh_truck_image_state()
returns trigger language plpgsql set search_path = '' as $$
declare
  v_id uuid := coalesce(new.truck_id, old.truck_id);
begin
  -- En ny eller utbytt bild på en publicerad profil behöver granskas.
  update truck.trucks set status = 'pending_approval' where id = v_id and status = 'approved';
  perform private.refresh_truck_readiness(v_id);
  if tg_op = 'UPDATE' and old.truck_id <> new.truck_id then
    update truck.trucks set status = 'pending_approval' where id = old.truck_id and status = 'approved';
    perform private.refresh_truck_readiness(old.truck_id);
  end if;
  return null;
end
$$;
create trigger truck_images_review after insert or update or delete on truck.truck_images
  for each row execute function private.refresh_truck_image_state();

create function private.truck_text(p_value text, p_limit integer default 120)
returns text language sql immutable set search_path = '' as $$
  select nullif(btrim(left(regexp_replace(p_value, '<[^>]*>', '', 'g'), p_limit)), '')
$$;

create function private.truck_url(p_value text, p_instagram boolean default false)
returns text language sql immutable set search_path = '' as $$
  select case
    when btrim(p_value) ~ '^https://[a-zA-Z0-9.-]+(:[0-9]+)?([/?#][^[:space:]<>]*)?$'
      then left(btrim(p_value), 500)
    when p_instagram and btrim(p_value) ~ '^@?[a-zA-Z0-9._]{1,30}$'
      then 'https://www.instagram.com/' || ltrim(btrim(p_value), '@')
  end
$$;

create function private.truck_answer_mapping()
returns table(identifier text, field text) language sql immutable set search_path = '' as $$
  values ('truck_company','company'), ('truck_driver','driver_name'),
    ('truck_registration','reg_number'), ('truck_country','country'), ('truck_city','city'),
    ('truck_brand','brand'), ('truck_model','model'), ('truck_model_year','year_model'),
    ('truck_engine_type','engine_type'), ('truck_engine_power','engine_power'),
    ('truck_bodywork','body_type'), ('truck_vehicle_height','vehicle_height'),
    ('truck_vehicle_length','vehicle_length'), ('truck_shirt_size','shirt_size'),
    ('truck_category','category'), ('truck_competition_class','competition_class'),
    ('truck_description','description'), ('truck_instagram','instagram'),
    ('truck_facebook','facebook'), ('truck_website','website'), ('truck_photographer','photographer')
$$;

-- Anropas med låst profil. Endast listade fält kopieras och tomma svar får rensa spegeln.
create function private.patch_truck(p_id uuid, p_patch jsonb, p_local boolean)
returns void language plpgsql set search_path = '' as $$
declare
  v_truck truck.trucks;
  v_next truck.trucks;
  v_patch jsonb;
  v_fields text[];
begin
  select * into strict v_truck from truck.trucks where id = p_id;
  select coalesce(jsonb_object_agg(k, case
      when k = 'year_model' then
        case when btrim(v #>> '{}') ~ '^[0-9]{4}$' then
          case when btrim(v #>> '{}')::integer between 1900 and extract(year from now()) + 1
            then to_jsonb(btrim(v #>> '{}')::integer) end
        end
      when k in ('instagram','website','facebook') then to_jsonb(private.truck_url(v #>> '{}', k = 'instagram'))
      when k = 'reg_number' then to_jsonb(upper(regexp_replace(private.truck_text(v #>> '{}', 30), '[[:space:]]', '', 'g')))
      when k = 'country' and btrim(v #>> '{}') ~ '^[a-zA-Z]{2}$' then to_jsonb(upper(btrim(v #>> '{}')))
      else to_jsonb(private.truck_text(v #>> '{}', case when k = 'description' then 2000 else 120 end))
    end), '{}'), coalesce(array_agg(k), '{}')
  into v_patch, v_fields
  from jsonb_each(p_patch) as patch(k, v)
  where p_local or not (k = any(v_truck.overridden_fields));

  v_next := jsonb_populate_record(v_truck, v_patch);
  if v_next is distinct from v_truck or (p_local and not v_fields <@ v_truck.overridden_fields) then
    update truck.trucks set
      company = v_next.company, driver_name = v_next.driver_name, reg_number = v_next.reg_number,
      country = v_next.country, city = v_next.city, brand = v_next.brand, model = v_next.model,
      year_model = v_next.year_model, engine_type = v_next.engine_type, engine_power = v_next.engine_power,
      body_type = v_next.body_type, vehicle_height = v_next.vehicle_height, vehicle_length = v_next.vehicle_length,
      shirt_size = v_next.shirt_size, category = v_next.category, competition_class = v_next.competition_class,
      description = v_next.description, instagram = v_next.instagram, facebook = v_next.facebook,
      website = v_next.website, photographer = v_next.photographer,
      overridden_fields = case when p_local then
        array(select distinct unnest(v_truck.overridden_fields || v_fields) order by 1)
        else v_truck.overridden_fields end,
      status = case
        when v_next is distinct from v_truck and status in ('approved','rejected') then 'pending_approval'
        else status end
    where id = p_id;
  end if;
  perform private.refresh_truck_readiness(p_id);
end
$$;

create function truck.update_my_truck(p_id uuid, p_patch jsonb)
returns truck.trucks language plpgsql security definer set search_path = '' as $$
declare result truck.trucks;
begin
  perform 1 from truck.trucks where id = p_id and owner_id = auth.uid() for update;
  if not found or not private.owns_truck(p_id) then
    raise exception 'Truckprofilen är inte tillgänglig' using errcode = '42501';
  end if;
  if jsonb_typeof(p_patch) is distinct from 'object' or exists (
    select 1 from jsonb_each(p_patch) as j(k, v)
    where k not in (select field from private.truck_answer_mapping() where field <> 'shirt_size')
      or jsonb_typeof(v) not in ('string','number','null')
  ) then
    raise exception 'Ändringen innehåller ett ogiltigt fält' using errcode = '22023';
  end if;
  perform private.patch_truck(p_id, p_patch, true);
  select * into result from truck.trucks where id = p_id;
  return result;
end
$$;

create function truck.claim_my_trucks()
returns integer language plpgsql security definer set search_path = '' as $$
declare v_count integer;
begin
  update truck.trucks t set owner_id = auth.uid()
  from ticketing.pretix_order_positions p
  join ticketing.pretix_orders o on o.id = p.order_id
  join ticketing.pretix_events e on e.id = o.pretix_event_id
  where t.position_id = p.id and t.owner_id is null and t.anonymized_at is null
    and e.mode = 'live' and not e.testmode and not o.testmode and o.anonymized_at is null
    and o.email_normalized = ticketing.verified_email();
  get diagnostics v_count = row_count;
  return v_count;
end
$$;

create function truck.set_my_truck_consent(p_id uuid, p_scope text, p_granted boolean, p_text_version text default null)
returns boolean language plpgsql security definer set search_path = '' as $$
declare v_changed boolean;
begin
  perform 1 from truck.trucks where id = p_id and owner_id = auth.uid() for update;
  if not found or not private.owns_truck(p_id) then
    raise exception 'Truckprofilen är inte tillgänglig' using errcode = '42501';
  end if;
  if p_scope is null or p_scope not in ('public_profile','public_registration','photo_use')
    or p_granted is null or (p_granted and nullif(btrim(p_text_version), '') is null)
    or length(p_text_version) > 120 then
    raise exception 'Ogiltigt samtycke eller textversion' using errcode = '22023';
  end if;
  v_changed := private.apply_truck_consent(p_id, p_scope, p_granted, p_text_version, 'account');
  perform private.refresh_truck_readiness(p_id);
  return v_changed;
end
$$;

create function truck.moderate_truck(p_id uuid, p_status text, p_reason text default null)
returns truck.trucks language plpgsql security definer set search_path = '' as $$
declare t truck.trucks;
begin
  select * into t from truck.trucks where id = p_id for update;
  if not found or not core.has_permission('truck.moderate', t.event_id) then
    raise exception 'Truckprofilen är inte tillgänglig för granskning' using errcode = '42501';
  end if;
  if t.owner_id = auth.uid() or exists (
    select 1 from ticketing.pretix_order_positions p join ticketing.pretix_orders o on o.id = p.order_id
    where p.id = t.position_id and o.email_normalized = ticketing.verified_email()
  ) then
    raise exception 'Ägaren får inte moderera sin egen truckprofil' using errcode = '42501';
  end if;
  if p_status is null or p_status not in ('approved','rejected','hidden')
    or (p_status in ('approved','rejected') and t.status <> 'pending_approval')
    or (p_status = 'approved' and not private.truck_ready(t))
    or (p_status in ('rejected','hidden') and private.truck_text(p_reason, 500) is null) then
    raise exception 'Truckprofilen kan inte få den valda statusen' using errcode = '22023';
  end if;
  update truck.trucks set status = p_status, is_public = (p_status = 'approved'),
    moderated_by = auth.uid(), moderated_at = clock_timestamp(), moderation_note = private.truck_text(p_reason, 500)
  where id = p_id returning * into t;
  return t;
end
$$;

create table ticketing.integration_jobs (
  id uuid primary key default gen_random_uuid(),
  pretix_event_id uuid not null references ticketing.pretix_events(id) on delete cascade,
  kind text not null check (kind in ('sync_order','sync_checkin','sync_catalog','refresh_quotas',
    'refresh_checkin_stats','sync_vouchers','poll_orders','reconcile','backfill_orders','purge_pii','send_alert')),
  dedupe_key text,
  args jsonb not null default '{}' check (jsonb_typeof(args) = 'object'),
  status text not null default 'pending' check (status in ('pending','running','done','dead')),
  priority integer not null default 100,
  attempts integer not null default 0,
  max_attempts integer not null default 8 check (max_attempts between 1 and 20),
  run_after timestamptz not null default now(),
  locked_by text,
  lease_token uuid,
  locked_until timestamptz,
  rerun boolean not null default false,
  last_error text,
  created_at timestamptz not null default now(),
  started_at timestamptz,
  finished_at timestamptz,
  replacement_id uuid references ticketing.integration_jobs(id) on delete set null,
  requeued_at timestamptz,
  check (status <> 'running' or (locked_by is not null and lease_token is not null and locked_until is not null))
);
create unique index integration_jobs_dedupe on ticketing.integration_jobs(pretix_event_id, kind, dedupe_key)
  where status in ('pending','running');
create index integration_jobs_claim on ticketing.integration_jobs(priority, run_after, created_at)
  where status = 'pending';
create index integration_jobs_expiry on ticketing.integration_jobs(locked_until) where status = 'running';
create index integration_jobs_event on ticketing.integration_jobs(pretix_event_id, kind, status, finished_at);

create table ticketing.integration_webhook_events (
  id uuid primary key default gen_random_uuid(),
  pretix_event_id uuid not null references ticketing.pretix_events(id) on delete cascade,
  idempotency_key text not null,
  notification_id text,
  action text not null,
  order_code text,
  position_id bigint,
  checkin_list_id bigint,
  payload jsonb,
  job_id uuid references ticketing.integration_jobs(id) on delete set null,
  status text not null check (status in ('queued','ignored','done','failed')),
  received_at timestamptz not null default now(),
  unique (pretix_event_id, idempotency_key)
);
create index integration_webhook_events_received on ticketing.integration_webhook_events(received_at);
create index integration_webhook_events_job on ticketing.integration_webhook_events(job_id) where job_id is not null;

create table ticketing.integration_log (
  id uuid primary key default gen_random_uuid(),
  pretix_event_id uuid not null references ticketing.pretix_events(id) on delete cascade,
  job_id uuid references ticketing.integration_jobs(id) on delete set null,
  at timestamptz not null default now(),
  level text not null check (level in ('debug','info','warn','error','critical')),
  kind text not null,
  http_status integer check (http_status between 100 and 599),
  duration_ms integer check (duration_ms >= 0),
  error_code text check (error_code ~ '^[a-z0-9_.-]{1,64}$')
);
create index integration_log_event on ticketing.integration_log(pretix_event_id, at desc);

create table ticketing.integration_sync_state (
  pretix_event_id uuid not null references ticketing.pretix_events(id) on delete cascade,
  key text not null,
  value jsonb not null,
  updated_at timestamptz not null default now(),
  primary key (pretix_event_id, key)
);
create table ticketing.sync_reconciliation_runs (
  id uuid primary key default gen_random_uuid(),
  pretix_event_id uuid not null references ticketing.pretix_events(id) on delete cascade,
  at timestamptz not null default now(),
  checked integer not null check (checked >= 0),
  missing integer not null default 0 check (missing >= 0),
  stale integer not null default 0 check (stale >= 0),
  orphan integer not null default 0 check (orphan >= 0),
  quota_mismatch integer not null default 0 check (quota_mismatch >= 0),
  ok boolean generated always as (missing + stale + orphan + quota_mismatch = 0) stored
);
create index sync_reconciliation_latest on ticketing.sync_reconciliation_runs(pretix_event_id, at desc);

create table ticketing.integration_alerts (
  pretix_event_id uuid not null references ticketing.pretix_events(id) on delete cascade,
  key text not null,
  severity text not null check (severity in ('low','medium','high','critical')),
  opened_at timestamptz not null default now(),
  last_sent_at timestamptz,
  resolved_at timestamptz,
  primary key (pretix_event_id, key)
);
create table ticketing.admin_actions (
  id uuid primary key default gen_random_uuid(),
  pretix_event_id uuid not null references ticketing.pretix_events(id) on delete cascade,
  at timestamptz not null default now(),
  actor_user_id uuid references core.profiles(id) on delete set null,
  action text not null,
  target text
);

create table private.pretix_api_rate_buckets (
  key text primary key,
  tokens numeric not null check (tokens >= 0),
  capacity integer not null check (capacity > 0),
  refill_per_second numeric not null check (refill_per_second > 0),
  updated_at timestamptz not null default clock_timestamp()
);
alter table private.pretix_api_rate_buckets enable row level security;
insert into private.pretix_api_rate_buckets(key, tokens, capacity, refill_per_second)
values ('pretix:read', 200, 200, 200.0/60), ('pretix:write', 40, 40, 40.0/60);

create function ticketing.take_api_tokens(p_key text, p_n integer default 1, p_pause interval default null)
returns numeric language plpgsql security definer set search_path = '' as $$
declare
  b private.pretix_api_rate_buckets;
  v_now timestamptz;
  v_tokens numeric;
begin
  select * into b from private.pretix_api_rate_buckets where key = p_key for update;
  if not found or p_n is null or p_n not between 1 and b.capacity
     or p_pause < interval '0' then
    raise exception 'Ogiltig anropsbudget' using errcode = '22023';
  end if;
  v_now := clock_timestamp();
  if p_pause is not null then
    update private.pretix_api_rate_buckets set tokens = 0,
      updated_at = greatest(updated_at, v_now + p_pause) where key = p_key;
    return greatest(0, extract(epoch from greatest(b.updated_at, v_now + p_pause) - v_now));
  end if;
  v_tokens := least(b.capacity, b.tokens + greatest(0, extract(epoch from v_now - b.updated_at)) * b.refill_per_second);
  update private.pretix_api_rate_buckets set
    tokens = case when v_tokens >= p_n then v_tokens - p_n else v_tokens end,
    updated_at = greatest(b.updated_at, v_now)
  where key = p_key;
  return greatest(0, extract(epoch from b.updated_at - v_now)) + greatest(0, p_n - v_tokens) / b.refill_per_second;
end
$$;

create function ticketing.integration_enqueue(
  p_kind text, p_event uuid, p_dedupe text, p_args jsonb default '{}',
  p_priority integer default 100, p_delay interval default '0'
)
returns uuid language sql set search_path = '' as $$
  insert into ticketing.integration_jobs as j (kind, pretix_event_id, dedupe_key, args, priority, run_after)
  values (p_kind, p_event, p_dedupe, p_args, p_priority, clock_timestamp() + p_delay)
  on conflict (pretix_event_id, kind, dedupe_key) where status in ('pending','running')
  do update set rerun = j.rerun or j.status = 'running'
  returning id
$$;

create function ticketing.integration_ingest_pretix_webhook(p_payload jsonb, p_signed_at bigint default null)
returns jsonb language plpgsql set search_path = '' as $$
declare
  v_now timestamptz := clock_timestamp();
  v_event uuid;
  v_action text := p_payload ->> 'action';
  v_notification text := p_payload ->> 'notification_id';
  v_code text := p_payload ->> 'code';
  v_position bigint := (p_payload ->> 'orderposition_id')::bigint;
  v_list bigint := (p_payload ->> 'checkin_list')::bigint;
  v_kind text;
  v_target text := 'event';
  v_priority integer := 150;
  v_key text;
  v_id uuid;
  v_job uuid;
  v_signal jsonb;
begin
  select id into v_event from ticketing.pretix_events
  where organizer_slug = p_payload ->> 'organizer' and event_slug = p_payload ->> 'event' and sync_enabled;
  if not found then return jsonb_build_object('ignored', true); end if;

  if not coalesce(v_action ~ '^[a-z0-9_.]{1,160}$', false)
     or (v_notification is not null and v_notification !~ '^[0-9]{1,32}$')
     or (v_code is not null and v_code !~ '^[A-Z0-9]{1,32}$')
     or v_position <= 0 or v_list <= 0 then
    raise exception 'Ogiltig Pretix-händelse' using errcode = '22023';
  end if;
  -- Behåll signalens tillåtna metadata. Läsmodellen hämtas senare från Pretix.
  v_signal := jsonb_strip_nulls(jsonb_build_object(
    'organizer', p_payload ->> 'organizer', 'event', p_payload ->> 'event', 'action', v_action,
    'notification_id', v_notification, 'code', v_code, 'orderposition_id', v_position, 'checkin_list', v_list));
  v_key := case when v_notification is not null then 'id:' || v_notification
    else 'hash:' || encode(sha256(convert_to(v_signal::text || ':' || floor(coalesce(p_signed_at, extract(epoch from v_now)) / 10)::text, 'UTF8')), 'hex') end;

  if v_action like 'pretix.event.order.%' and v_code is not null then
    v_kind := 'sync_order';
    v_target := v_code;
    v_priority := 100;
  elsif v_action in ('pretix.event.checkin','pretix.event.checkin.reverted') and v_position is not null then
    v_kind := 'sync_checkin';
    v_target := v_position::text;
    v_priority := 50;
  elsif v_action ~ '^pretix\.event\.(item\.|quota\.|changed$|live\.|testmode\.)' then
    v_kind := 'sync_catalog';
  elsif v_action ~ '^pretix\.(event\.)?voucher\.' then
    v_kind := 'sync_vouchers';
  elsif v_action ~ '^pretix\.(event\.)?(waitinglist|waiting_list)\.' then
    v_kind := 'refresh_quotas';
  end if;

  insert into ticketing.integration_webhook_events (pretix_event_id, idempotency_key, notification_id,
    action, order_code, position_id, checkin_list_id, payload, status)
  values (v_event, v_key, v_notification, v_action, v_code, v_position, v_list, v_signal,
    case when v_kind is null then 'ignored' else 'queued' end)
  on conflict (pretix_event_id, idempotency_key) do nothing returning id into v_id;
  if not found then return jsonb_build_object('duplicate', true); end if;

  if v_kind is not null then
    v_job := ticketing.integration_enqueue(v_kind, v_event, v_target,
      case v_kind when 'sync_order' then jsonb_build_object('code', v_code)
        when 'sync_checkin' then jsonb_build_object('position_id', v_position)
        else '{}' end, v_priority,
      case when v_priority = 150 then interval '5 seconds' else interval '0' end);
    update ticketing.integration_webhook_events set job_id = v_job where id = v_id;
    if v_kind = 'sync_order' then
      perform ticketing.integration_enqueue('refresh_quotas', v_event, 'event', '{}', 150, interval '5 seconds');
    end if;
  end if;
  return jsonb_build_object('duplicate', false, 'ignored', v_kind is null);
end
$$;

create function ticketing.integration_claim_jobs(p_worker text, p_limit integer, p_lease interval default '2 minutes')
returns setof ticketing.integration_jobs language plpgsql set search_path = '' as $$
declare v_now timestamptz := clock_timestamp();
begin
  if p_limit is null or p_limit not between 1 and 100 or p_lease is null
    or p_lease not between interval '1 second' and interval '30 minutes'
    or nullif(btrim(p_worker), '') is null or length(p_worker) > 120 then
    raise exception 'Ogiltiga köparametrar' using errcode = '22023';
  end if;
  with exhausted as (
    select id from ticketing.integration_jobs where status = 'running' and locked_until <= v_now
      and attempts >= max_attempts for update skip locked
  ), dead as (
    update ticketing.integration_jobs j set status = 'dead', finished_at = v_now,
      last_error = 'lease_expired', locked_by = null, locked_until = null, lease_token = null
    from exhausted x where j.id = x.id returning j.id
  )
  update ticketing.integration_webhook_events w set status = 'failed'
  from dead where w.job_id = dead.id and w.status = 'queued';

  return query
    with candidates as (
      select j.id from ticketing.integration_jobs j
      join ticketing.pretix_events e on e.id = j.pretix_event_id and e.sync_enabled
      where (j.status = 'pending' and j.run_after <= v_now)
         or (j.status = 'running' and j.locked_until <= v_now and j.attempts < j.max_attempts)
      order by j.priority, j.run_after, j.created_at, j.id
      limit p_limit for update of j skip locked
    )
    update ticketing.integration_jobs j set status = 'running', locked_by = p_worker,
      lease_token = gen_random_uuid(), locked_until = v_now + p_lease, attempts = j.attempts + 1,
      started_at = v_now, rerun = false
    from candidates c where j.id = c.id returning j.*;
end
$$;

create function ticketing.integration_finish_job(
  p_id uuid, p_lease_token uuid, p_ok boolean, p_error_code text default null,
  p_retry_after interval default null, p_permanent boolean default false
)
returns boolean language plpgsql set search_path = '' as $$
declare
  j ticketing.integration_jobs;
  v_now timestamptz;
  v_status text;
  v_attempts integer;
  v_after timestamptz;
begin
  select * into j from ticketing.integration_jobs where id = p_id and status = 'running'
    and lease_token = p_lease_token for update;
  v_now := clock_timestamp();
  if not found or j.locked_until <= v_now then return false; end if;
  if p_ok is null or p_permanent is null or p_error_code !~ '^[a-z0-9_.-]{1,64}$'
     or p_retry_after < interval '0' then
    raise exception 'Ogiltigt jobbresultat' using errcode = '22023';
  end if;

  v_attempts := j.attempts;
  v_after := v_now;
  v_status := 'pending';
  if p_ok then
    v_status := case when j.rerun then 'pending' else 'done' end;
    if j.rerun then v_attempts := 0; end if;
  elsif p_permanent then
    v_status := 'dead';
  elsif p_retry_after is not null then
    v_attempts := greatest(0, j.attempts - 1);
    v_after := v_now + p_retry_after;
  elsif j.attempts >= j.max_attempts then
    v_status := 'dead';
  else
    v_after := v_now + least(interval '6 hours',
      interval '30 seconds' * power(4, j.attempts - 1) * (0.8 + random() * 0.4));
  end if;

  update ticketing.integration_jobs set status = v_status, attempts = v_attempts, run_after = v_after,
    locked_by = null, locked_until = null, lease_token = null, rerun = false,
    last_error = case when not p_ok then coalesce(p_error_code, 'worker_failed') end,
    finished_at = case when v_status in ('done','dead') then v_now end
  where id = p_id;
  if v_status in ('done','dead') then
    update ticketing.integration_webhook_events set status = case when p_ok then 'done' else 'failed' end
    where job_id = p_id and status = 'queued';
  end if;
  insert into ticketing.integration_log(pretix_event_id, job_id, level, kind, duration_ms, error_code, http_status)
  values (j.pretix_event_id, j.id, case when p_ok then 'info' else 'warn' end, 'job.' || v_status,
    least(2147483647, extract(epoch from v_now - j.started_at) * 1000)::integer, p_error_code,
    case when p_retry_after is not null then 429 end);
  return true;
end
$$;

create function ticketing.integration_requeue_dead(p_id uuid)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  j ticketing.integration_jobs;
  v_event uuid;
  v_job uuid;
begin
  select * into j from ticketing.integration_jobs where id = p_id and status = 'dead' for update;
  select event_id into v_event from ticketing.pretix_events where id = j.pretix_event_id and sync_enabled;
  if not found or not core.has_permission('ticketing.write', v_event) then
    raise exception 'Jobbet är inte tillgängligt' using errcode = '42501';
  end if;
  if j.requeued_at is not null then return j.replacement_id; end if;
  v_job := ticketing.integration_enqueue(j.kind, j.pretix_event_id, j.dedupe_key, j.args, j.priority);
  update ticketing.integration_jobs set replacement_id = v_job, requeued_at = clock_timestamp() where id = j.id;
  update ticketing.integration_webhook_events set job_id = v_job, status = 'queued'
    where job_id = p_id and status = 'failed';
  insert into ticketing.admin_actions(pretix_event_id, actor_user_id, action, target)
    values (j.pretix_event_id, auth.uid(), 'requeue_dead', p_id::text);
  return v_job;
end
$$;

create function ticketing.integration_request_sync(p_event uuid, p_kind text, p_code text default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_event uuid;
begin
  select event_id into v_event from ticketing.pretix_events where id = p_event and sync_enabled;
  if not found or not core.has_permission('ticketing.write', v_event) then
    raise exception 'Eventet är inte tillgängligt för synk' using errcode = '42501';
  end if;
  if p_kind is null or p_kind not in ('sync_catalog','sync_order','backfill_orders','reconcile')
     or (p_kind = 'sync_order' and not coalesce(p_code ~ '^[A-Z0-9]{1,32}$', false))
     or (p_kind <> 'sync_order' and p_code is not null) then
    raise exception 'Ogiltig synkåtgärd' using errcode = '22023';
  end if;
  insert into ticketing.admin_actions(pretix_event_id, actor_user_id, action, target)
  values (p_event, auth.uid(), p_kind, p_code);
  return ticketing.integration_enqueue(p_kind, p_event, coalesce(p_code, 'event'),
    case when p_code is null then '{}' else jsonb_build_object('code', p_code) end,
    case when p_kind in ('backfill_orders','reconcile') then 300 else 100 end);
end
$$;

-- Körs av en intern schemaläggare. Vattenmärket gör anrop inom samma
-- tidslucka idempotenta även om en worker redan har hunnit slutföra jobbet.
create function ticketing.integration_schedule_jobs(p_now timestamptz default clock_timestamp())
returns integer language plpgsql set search_path = '' as $$
declare
  j record;
  v_count integer := 0;
begin
  if p_now is null then raise exception 'Tidpunkt krävs' using errcode = '22023'; end if;
  for j in
    select e.id, rule.kind, rule.priority, date_bin(rule.cadence, p_now, '2000-01-01 UTC') as slot
    from ticketing.pretix_events e join core.events c on c.id = e.event_id
    cross join lateral (select e.is_live and e.mode = 'live' and not e.testmode
      and (e.presale_start is null or p_now >= e.presale_start)
      and (e.presale_end is null or p_now < e.presale_end) as on_sale) sale
    cross join lateral (values
      ('poll_orders', interval '5 minutes', 120, e.last_catalog_sync_at is not null),
      ('sync_catalog', interval '1 day', 150, true),
      ('refresh_quotas', case when p_now between e.presale_start and e.presale_start + interval '30 minutes'
        then interval '10 seconds' else interval '1 minute' end, 150, sale.on_sale),
      ('refresh_checkin_stats', interval '30 seconds', 60,
        e.mode = 'live' and not e.testmode and p_now between c.starts_at and c.ends_at),
      ('reconcile', interval '1 day', 300, e.last_catalog_sync_at is not null)
    ) as rule(kind, cadence, priority, active)
    where e.sync_enabled and rule.active
    order by e.id, rule.kind
  loop
    insert into ticketing.integration_sync_state as s(pretix_event_id, key, value, updated_at)
    values (j.id, 'schedule:' || j.kind, to_jsonb(j.slot), j.slot)
    on conflict (pretix_event_id, key) do update set value = excluded.value, updated_at = excluded.updated_at
    where s.updated_at < excluded.updated_at;
    if found then
      perform ticketing.integration_enqueue(j.kind, j.id, 'event', '{}', j.priority);
      v_count := v_count + 1;
    end if;
  end loop;
  return v_count;
end
$$;

-- Flytta vattenmärket först när hela sidan har applicerats och leasen fortfarande gäller.
create function ticketing.integration_checkpoint(p_id uuid, p_lease_token uuid, p_checkpoint jsonb)
returns boolean language plpgsql set search_path = '' as $$
declare j ticketing.integration_jobs;
begin
  select * into j from ticketing.integration_jobs where id = p_id and status = 'running'
    and lease_token = p_lease_token and kind in ('poll_orders','backfill_orders') for update;
  if not found or j.locked_until <= clock_timestamp() then return false; end if;
  if jsonb_typeof(p_checkpoint) is distinct from 'object' or octet_length(p_checkpoint::text) > 4096 then
    raise exception 'Ogiltigt vattenmärke' using errcode = '22023';
  end if;
  insert into ticketing.integration_sync_state(pretix_event_id, key, value)
  values (j.pretix_event_id, 'checkpoint:' || j.kind, p_checkpoint)
  on conflict (pretix_event_id, key) do update set value = excluded.value, updated_at = clock_timestamp();
  return true;
end
$$;

create function ticketing.integration_purge_history()
returns void language sql set search_path = '' as $$
  update ticketing.integration_webhook_events set payload = null
    where received_at < now() - interval '30 days' and payload is not null;
  delete from ticketing.integration_webhook_events where received_at < now() - interval '90 days'
    and status in ('ignored','done');
  delete from ticketing.integration_log where at < now() - interval '90 days'
    or (level = 'debug' and at < now() - interval '7 days');
  delete from ticketing.integration_jobs where (status = 'done' and finished_at < now() - interval '14 days')
    or (status = 'dead' and requeued_at < now() - interval '90 days');
$$;


-- Katalog och kvoter levereras som fullständiga, tidsstämplade ögonblicksbilder.
create function ticketing.pretix_apply_catalog(
  p_event uuid, p_captured_at timestamptz, p_event_data jsonb,
  p_items jsonb, p_variations jsonb, p_checkin_lists jsonb
)
returns boolean language plpgsql set search_path = '' as $$
begin
  if p_captured_at is null or jsonb_typeof(p_event_data) is distinct from 'object'
    or jsonb_typeof(p_items) is distinct from 'array' or jsonb_typeof(p_variations) is distinct from 'array'
    or jsonb_typeof(p_checkin_lists) is distinct from 'array' then
    raise exception 'Ofullständig Pretix-katalog' using errcode = '22023';
  end if;
  update ticketing.pretix_events set
    is_live = (p_event_data ->> 'is_live')::boolean,
    testmode = (p_event_data ->> 'testmode')::boolean,
    presale_start = (p_event_data ->> 'presale_start')::timestamptz,
    presale_end = (p_event_data ->> 'presale_end')::timestamptz,
    last_catalog_sync_at = p_captured_at
  where id = p_event and sync_enabled and (last_catalog_sync_at is null or last_catalog_sync_at < p_captured_at);
  if not found then return false; end if;

  insert into ticketing.pretix_items (pretix_event_id, pretix_item_id, name, description, category_name, default_price, currency, tax_rate, active, admission, require_voucher, hidden, available_from, available_until, max_per_order, sort_order)
  select p_event, r.pretix_item_id, r.name, r.description, r.category_name, r.default_price, r.currency, r.tax_rate, coalesce(r.active, true), coalesce(r.admission, false), coalesce(r.require_voucher, false), coalesce(r.hidden, false), r.available_from, r.available_until, r.max_per_order, coalesce(r.sort_order, 0)
  from jsonb_populate_recordset(null::ticketing.pretix_items, p_items) r
  on conflict (pretix_event_id, pretix_item_id) do update set
    name = excluded.name,
    description = excluded.description,
    category_name = excluded.category_name,
    default_price = excluded.default_price,
    currency = excluded.currency,
    tax_rate = excluded.tax_rate,
    active = excluded.active,
    admission = excluded.admission,
    require_voucher = excluded.require_voucher,
    hidden = excluded.hidden,
    available_from = excluded.available_from,
    available_until = excluded.available_until,
    max_per_order = excluded.max_per_order,
    sort_order = excluded.sort_order;

  -- Behåll lokala produktroller när en produkt försvinner ur en katalog.
  update ticketing.pretix_items i set active = false where i.pretix_event_id = p_event and i.active
    and not exists (select 1 from jsonb_populate_recordset(null::ticketing.pretix_items, p_items) r
      where r.pretix_item_id = i.pretix_item_id);
  delete from ticketing.pretix_item_variations where pretix_event_id = p_event;

  insert into ticketing.pretix_item_variations (pretix_event_id, pretix_item_id, pretix_variation_id, name, price, active)
  select p_event, r.pretix_item_id, r.pretix_variation_id, r.name, r.price, coalesce(r.active, true)
  from jsonb_populate_recordset(null::ticketing.pretix_item_variations, p_variations) r
  on conflict (pretix_event_id, pretix_variation_id) do update set
    pretix_item_id = excluded.pretix_item_id,
    name = excluded.name,
    price = excluded.price,
    active = excluded.active;

  insert into ticketing.pretix_checkin_lists (pretix_event_id, pretix_list_id, name, all_products, include_pending, allow_multiple_entries, allow_entry_after_exit)
  select p_event, r.pretix_list_id, r.name, r.all_products, r.include_pending, r.allow_multiple_entries, r.allow_entry_after_exit
  from jsonb_populate_recordset(null::ticketing.pretix_checkin_lists, p_checkin_lists) r
  on conflict (pretix_event_id, pretix_list_id) do update set
    name = excluded.name,
    all_products = excluded.all_products,
    include_pending = excluded.include_pending,
    allow_multiple_entries = excluded.allow_multiple_entries,
    allow_entry_after_exit = excluded.allow_entry_after_exit;

  delete from ticketing.pretix_checkin_lists l where l.pretix_event_id = p_event
    and not exists (select 1 from jsonb_populate_recordset(null::ticketing.pretix_checkin_lists, p_checkin_lists) r
      where r.pretix_list_id = l.pretix_list_id);
  return true;
end
$$;

create function ticketing.pretix_apply_quotas(p_event uuid, p_captured_at timestamptz, p_quotas jsonb)
returns boolean language plpgsql set search_path = '' as $$
begin
  if p_captured_at is null or jsonb_typeof(p_quotas) is distinct from 'array' then
    raise exception 'Ofullständig Pretix-kvotbild' using errcode = '22023';
  end if;
  update ticketing.pretix_events set last_quota_sync_at = p_captured_at
  where id = p_event and sync_enabled and (last_quota_sync_at is null or last_quota_sync_at < p_captured_at);
  if not found then return false; end if;
  delete from ticketing.pretix_quotas where pretix_event_id = p_event;

  insert into ticketing.pretix_quotas (pretix_event_id, availability_synced_at, pretix_quota_id, name, size, closed, close_when_sold_out, item_ids, variation_ids, available, available_number, paid_orders, pending_orders, cart_positions, blocking_vouchers, waiting_list, exited_orders)
  select p_event, p_captured_at, r.pretix_quota_id, r.name, r.size, coalesce(r.closed, false), coalesce(r.close_when_sold_out, false), coalesce(r.item_ids, '{}'), coalesce(r.variation_ids, '{}'), r.available, r.available_number, r.paid_orders, r.pending_orders, r.cart_positions, r.blocking_vouchers, r.waiting_list, r.exited_orders
  from jsonb_populate_recordset(null::ticketing.pretix_quotas, p_quotas) r
  on conflict (pretix_event_id, pretix_quota_id) do update set
    name = excluded.name,
    size = excluded.size,
    closed = excluded.closed,
    close_when_sold_out = excluded.close_when_sold_out,
    item_ids = excluded.item_ids,
    variation_ids = excluded.variation_ids,
    available = excluded.available,
    available_number = excluded.available_number,
    paid_orders = excluded.paid_orders,
    pending_orders = excluded.pending_orders,
    cart_positions = excluded.cart_positions,
    blocking_vouchers = excluded.blocking_vouchers,
    waiting_list = excluded.waiting_list,
    exited_orders = excluded.exited_orders;

  return true;
end
$$;

create function ticketing.pretix_apply_vouchers(p_event uuid, p_captured_at timestamptz, p_vouchers jsonb)
returns boolean language plpgsql set search_path = '' as $$
begin
  if p_captured_at is null or jsonb_typeof(p_vouchers) is distinct from 'array' then
    raise exception 'Ofullständig Pretix-voucherbild' using errcode = '22023';
  end if;
  insert into ticketing.integration_sync_state as s (pretix_event_id, key, value, updated_at)
    select id, 'vouchers', '{}', p_captured_at from ticketing.pretix_events where id = p_event and sync_enabled
    on conflict (pretix_event_id, key) do update set updated_at = excluded.updated_at
    where s.updated_at < excluded.updated_at;
  if not found then return false; end if;
  delete from ticketing.pretix_vouchers where pretix_event_id = p_event;

  insert into ticketing.pretix_vouchers (pretix_event_id, pretix_voucher_id, max_usages, redeemed, valid_until, block_quota, allow_ignore_quota, price_mode, value, item_id, variation_id, quota_id, tag)
  select p_event, r.pretix_voucher_id, coalesce(r.max_usages, 1), coalesce(r.redeemed, 0), r.valid_until, r.block_quota, r.allow_ignore_quota, r.price_mode, r.value, r.item_id, r.variation_id, r.quota_id, r.tag
  from jsonb_populate_recordset(null::ticketing.pretix_vouchers, p_vouchers) r
  on conflict (pretix_event_id, pretix_voucher_id) do update set
    max_usages = excluded.max_usages,
    redeemed = excluded.redeemed,
    valid_until = excluded.valid_until,
    block_quota = excluded.block_quota,
    allow_ignore_quota = excluded.allow_ignore_quota,
    price_mode = excluded.price_mode,
    value = excluded.value,
    item_id = excluded.item_id,
    variation_id = excluded.variation_id,
    quota_id = excluded.quota_id,
    tag = excluded.tag;

  return true;
end
$$;


create function private.sync_order_trucks(p_order uuid)
returns void language plpgsql set search_path = '' as $$
declare
  o ticketing.pretix_orders;
  e ticketing.pretix_events;
  p record;
  t truck.trucks;
  v_owner uuid;
  v_eligible boolean;
  v_answers jsonb;
  v_patch jsonb;
  v_version text;
  v_scope text;
  v_identifier text;
begin
  select * into strict o from ticketing.pretix_orders where id = p_order;
  select * into strict e from ticketing.pretix_events where id = o.pretix_event_id;
  select consent_text_version into v_version from ticketing.ticket_display_settings where pretix_event_id = e.id;
  select (array_agg(u.id))[1] into v_owner
  from auth.users u join core.profiles profile on profile.id = u.id and profile.active
  where u.email_confirmed_at is not null and lower(btrim(u.email)) = o.email_normalized
  having count(*) = 1;

  for p in
    select pos.*, i.role from ticketing.pretix_order_positions pos
    left join ticketing.pretix_items i on i.pretix_event_id = pos.pretix_event_id and i.pretix_item_id = pos.item_id
    where pos.order_id = p_order order by pos.id
  loop
    select * into t from truck.trucks where position_id = p.id for update;
    if t.anonymized_at is not null then continue; end if;
    v_eligible := e.mode = 'live' and not e.testmode and not o.testmode
      and o.status_code in ('n','p') and not o.require_approval
      and not p.canceled and not p.missing_in_pretix and not p.blocked
      and coalesce(p.role = 'ticket_vehicle', false)
      and (t.owner_id is null or t.owner_id = v_owner and v_owner is not null);
    if t.id is null then
      if not v_eligible then continue; end if;
      insert into truck.trucks(event_id, pretix_event_id, position_id, source, owner_id, ticket_eligible, arrived_at)
      values (e.event_id, e.id, p.id, 'pretix', v_owner, true, p.first_checkin_at) returning * into t;
    elsif t.ticket_eligible is distinct from v_eligible
      or (v_eligible and t.owner_id is null and v_owner is not null) then
      update truck.trucks set ticket_eligible = v_eligible,
        owner_id = coalesce(owner_id, case when v_eligible then v_owner end),
        status = case when v_eligible and not t.ticket_eligible then 'incomplete' else status end
      where id = t.id;
    end if;
    if not v_eligible then continue; end if;

    select coalesce(jsonb_object_agg(a.question_identifier, a.answer), '{}') into v_answers
      from ticketing.pretix_position_answers a where a.position_id = p.id;
    select jsonb_object_agg(m.field, v_answers -> m.identifier) into v_patch
      from private.truck_answer_mapping() m;
    perform private.patch_truck(t.id, v_patch, false);
    for v_scope, v_identifier in
      values ('public_profile','truck_public_consent'), ('public_registration','truck_public_registration'),
        ('photo_use','truck_photo_consent')
    loop
      perform private.apply_truck_consent(t.id, v_scope,
        coalesce(lower(btrim(v_answers ->> v_identifier)) in ('yes','true','1','ja'), false),
        v_version, 'pretix_answer');
    end loop;
    perform private.refresh_truck_readiness(t.id);
  end loop;
end
$$;

-- p_order är en normaliserad order. Positioner och ekonomiska sammanfattningar är kompletta listor.
-- Svar har formen {question_identifier, answer, option_identifiers}; QR, ordersecret och
-- betalningsleverantörens rådata plockas aldrig upp från ögonblicksbilden.
create function ticketing.pretix_apply_order(
  p_event uuid, p_order jsonb, p_positions jsonb, p_payments jsonb default '[]', p_refunds jsonb default '[]'
)
returns boolean language plpgsql security definer set search_path = '' as $$
declare
  snapshot ticketing.pretix_orders := jsonb_populate_record(null::ticketing.pretix_orders, p_order);
  o ticketing.pretix_orders;
  v_pos_input record;
  v_position uuid;
  v_hide_position_pii boolean;
  v_purged boolean;
  v_seen uuid[] := '{}';
begin
  if jsonb_typeof(p_order) is distinct from 'object' or jsonb_typeof(p_positions) is distinct from 'array'
    or jsonb_typeof(p_payments) is distinct from 'array' or jsonb_typeof(p_refunds) is distinct from 'array'
    or snapshot.pretix_last_modified is null then
    raise exception 'Ofullständig Pretix-order' using errcode = '22023';
  end if;
  -- Samma låsordning för katalog, radering, gallring och ordersynk.
  perform 1 from ticketing.pretix_events where id = p_event and sync_enabled for no key update;
  if not found then return false; end if;
  if exists (select 1 from ticketing.pretix_order_tombstones
    where pretix_event_id = p_event and order_code = snapshot.pretix_order_id) then return false; end if;
  select exists (select 1 from ticketing.integration_sync_state where pretix_event_id = p_event and key = 'pii_purged')
    into v_purged;
  select * into o from ticketing.pretix_orders
    where pretix_event_id = p_event and pretix_order_id = snapshot.pretix_order_id;
  if o.pretix_last_modified > snapshot.pretix_last_modified or o.deleted_in_pretix_at is not null then
    return false;
  end if;
  -- Workern använder markören när Pretix uttryckligen har anonymiserat ordern.
  v_purged := v_purged or coalesce((p_order ->> 'anonymized')::boolean, false);
  if v_purged and o.id is not null then perform private.anonymize_pretix_order(o.id); end if;
  if o.pretix_last_modified = snapshot.pretix_last_modified then
    if not v_purged and o.anonymized_at is null then perform private.sync_order_trucks(o.id); end if;
    return false;
  end if;

  insert into ticketing.pretix_orders as dst
    (pretix_event_id, pretix_order_id, status_code, testmode, currency, total, email, name, sales_channel,
      require_approval, pretix_last_modified, cancellation_date, anonymized_at)
  values (p_event, snapshot.pretix_order_id, snapshot.status_code, coalesce(snapshot.testmode, false),
    snapshot.currency, snapshot.total,
    case when not v_purged then nullif(btrim(left(snapshot.email, 320)), '') end,
    case when not v_purged then nullif(btrim(left(snapshot.name, 200)), '') end,
    snapshot.sales_channel, coalesce(snapshot.require_approval, false), snapshot.pretix_last_modified, snapshot.cancellation_date,
    case when v_purged then clock_timestamp() end)
  on conflict (pretix_event_id, pretix_order_id) do update set
    status_code = excluded.status_code, testmode = excluded.testmode, currency = excluded.currency, total = excluded.total,
    email = case when dst.anonymized_at is null then excluded.email end,
    name = case when dst.anonymized_at is null then excluded.name end,
    sales_channel = excluded.sales_channel, require_approval = excluded.require_approval,
    pretix_last_modified = excluded.pretix_last_modified, cancellation_date = excluded.cancellation_date
  returning * into o;

  for v_pos_input in select * from jsonb_to_recordset(p_positions) as x(
    pretix_position_id bigint, positionid integer, item_id bigint, variation_id bigint, price numeric,
    canceled boolean, addon_to bigint, attendee_name text, attendee_email text, blocked boolean,
    valid_from timestamptz, valid_until timestamptz, answers jsonb
  ) order by pretix_position_id
  loop
    perform 1 from ticketing.pretix_order_positions
      where pretix_event_id = p_event and pretix_position_id = v_pos_input.pretix_position_id for update;
    v_hide_position_pii := o.anonymized_at is not null or exists (
      select 1 from truck.trucks t join ticketing.pretix_order_positions pos on pos.id = t.position_id
      where pos.pretix_event_id = p_event and pos.pretix_position_id = v_pos_input.pretix_position_id
        and t.anonymized_at is not null
    );
    insert into ticketing.pretix_order_positions as dst
      (pretix_event_id, order_id, pretix_position_id, positionid, item_id, variation_id, price, canceled,
        addon_to, attendee_name, attendee_email, blocked, valid_from, valid_until)
    values (p_event, o.id, v_pos_input.pretix_position_id, v_pos_input.positionid, v_pos_input.item_id, v_pos_input.variation_id, v_pos_input.price,
      coalesce(v_pos_input.canceled, false), v_pos_input.addon_to,
      case when not v_hide_position_pii then nullif(btrim(left(v_pos_input.attendee_name, 200)), '') end,
      case when not v_hide_position_pii then nullif(btrim(left(v_pos_input.attendee_email, 320)), '') end,
      coalesce(v_pos_input.blocked, false), v_pos_input.valid_from, v_pos_input.valid_until)
    on conflict (pretix_event_id, pretix_position_id) do update set
      positionid = excluded.positionid, item_id = excluded.item_id, variation_id = excluded.variation_id,
      price = excluded.price, canceled = excluded.canceled, missing_in_pretix = false, addon_to = excluded.addon_to,
      attendee_name = excluded.attendee_name, attendee_email = excluded.attendee_email, blocked = excluded.blocked,
      valid_from = excluded.valid_from, valid_until = excluded.valid_until
    where dst.order_id = excluded.order_id returning id into v_position;
    if not found or v_position = any(v_seen) then
      raise exception 'Positionen förekommer flera gånger eller tillhör en annan order' using errcode = '22023';
    end if;
    v_seen := array_append(v_seen, v_position);

    delete from ticketing.pretix_position_answers where position_id = v_position;
    if not v_hide_position_pii and not coalesce(v_pos_input.canceled, false) then
      insert into ticketing.pretix_position_answers(position_id, question_identifier, answer, option_identifiers)
      select v_position, a.question_identifier, private.truck_text(a.answer, 2000), coalesce(a.option_identifiers, '{}')
      from jsonb_populate_recordset(null::ticketing.pretix_position_answers, coalesce(v_pos_input.answers, '[]')) a
      where exists (select 1 from ticketing.pretix_question_allowlist l
                    where l.pretix_event_id = p_event and l.question_identifier = a.question_identifier)
        or a.question_identifier in ('truck_public_consent','truck_public_registration','truck_photo_consent')
        or exists (select 1 from private.truck_answer_mapping() m where m.identifier = a.question_identifier);
    end if;
  end loop;

  update ticketing.pretix_order_positions set missing_in_pretix = true, canceled = true,
    attendee_name = null, attendee_email = null
    where order_id = o.id and not (id = any(v_seen)) and not missing_in_pretix;
  delete from ticketing.pretix_position_answers a using ticketing.pretix_order_positions p
    where p.order_id = o.id and p.missing_in_pretix and a.position_id = p.id;

  delete from ticketing.pretix_payments where order_id = o.id;
  insert into ticketing.pretix_payments(order_id, pretix_payment_id, provider, state, amount, created_at, payment_date)
  select o.id, r.pretix_payment_id, r.provider, r.state, r.amount, r.created_at, r.payment_date
  from jsonb_populate_recordset(null::ticketing.pretix_payments, p_payments) r;
  delete from ticketing.pretix_refunds where order_id = o.id;
  insert into ticketing.pretix_refunds(order_id, pretix_refund_id, provider, state, source, amount, created_at, execution_date)
  select o.id, r.pretix_refund_id, r.provider, r.state, r.source, r.amount, r.created_at, r.execution_date
  from jsonb_populate_recordset(null::ticketing.pretix_refunds, p_refunds) r;

  if not v_purged and o.anonymized_at is null then perform private.sync_order_trucks(o.id); end if;
  return true;
end
$$;

create function ticketing.pretix_apply_checkins(
  p_event uuid, p_position bigint, p_captured_at timestamptz, p_checkins jsonb
)
returns boolean language plpgsql set search_path = '' as $$
declare p ticketing.pretix_order_positions;
begin
  if p_captured_at is null or jsonb_typeof(p_checkins) is distinct from 'array' then
    raise exception 'Ofullständig Pretix-incheckning' using errcode = '22023';
  end if;
  select pos.* into p from ticketing.pretix_order_positions pos
  join ticketing.pretix_events e on e.id = pos.pretix_event_id and e.sync_enabled
  where pos.pretix_event_id = p_event and pos.pretix_position_id = p_position
  for update of pos;
  if not found then
    raise exception 'Synka ordern innan incheckningen' using errcode = 'P0002';
  end if;
  if p.checkins_synced_at >= p_captured_at then return false; end if;

  delete from ticketing.pretix_checkins where position_id = p.id;
  insert into ticketing.pretix_checkins(position_id, pretix_event_id, pretix_list_id, type,
    occurred_at, gate, device, auto_checked_in)
  select p.id, p_event, r.pretix_list_id, r.type, r.occurred_at, r.gate, r.device, coalesce(r.auto_checked_in, false)
  from jsonb_populate_recordset(null::ticketing.pretix_checkins, p_checkins) r;

  update ticketing.pretix_order_positions pos set
    checkins_synced_at = p_captured_at,
    first_checkin_at = stats.first_entry,
    last_checkin_type = stats.latest_type,
    checked_in = coalesce(stats.latest_type = 'entry', false)
  from (
    select min(c.occurred_at) filter (where c.type = 'entry') as first_entry,
      (array_agg(c.type order by c.occurred_at desc, c.type desc, c.pretix_list_id))[1] as latest_type
    from ticketing.pretix_checkins c where c.position_id = p.id
  ) stats where pos.id = p.id returning pos.* into p;
  update truck.trucks set arrived_at = p.first_checkin_at
    where position_id = p.id and anonymized_at is null and arrived_at is distinct from p.first_checkin_at;
  return true;
end
$$;

-- Aggregaten måste komma från en arbetsgång som utesluter testordrar.
create function ticketing.pretix_apply_checkin_stats(
  p_event uuid, p_list bigint, p_captured_at timestamptz, p_checkin_count integer,
  p_position_count integer, p_inside_count integer, p_per_item jsonb default '[]'
)
returns boolean language plpgsql set search_path = '' as $$
begin
  if p_captured_at is null or jsonb_typeof(p_per_item) is distinct from 'array' then
    raise exception 'Ogiltig incheckningsstatistik' using errcode = '22023';
  end if;
  insert into ticketing.checkin_stats_current as s
    (pretix_event_id, pretix_list_id, checkin_count, position_count, inside_count, per_item, captured_at)
  select p_event, p_list, p_checkin_count, p_position_count, p_inside_count,
    coalesce((select jsonb_agg(to_jsonb(r)) from jsonb_to_recordset(p_per_item)
      as r(item_id bigint, checkin_count integer, position_count integer, inside_count integer)), '[]'), p_captured_at
  from ticketing.pretix_events e where e.id = p_event and e.sync_enabled and e.mode = 'live' and not e.testmode
  on conflict (pretix_event_id, pretix_list_id) do update set checkin_count = excluded.checkin_count,
    position_count = excluded.position_count, inside_count = excluded.inside_count,
    per_item = excluded.per_item, captured_at = excluded.captured_at
  where s.captured_at < excluded.captured_at;
  return found;
end
$$;

create function private.anonymize_truck(p_id uuid)
returns void language plpgsql set search_path = '' as $$
declare v_scope text;
begin
  update truck.trucks set
    anonymized_at = clock_timestamp(), status = 'hidden', owner_id = null, is_public = false,
    public_consent = false, public_registration = false, consent_withdrawn_at = clock_timestamp(),
    company = null, driver_name = null, reg_number = null, country = null, city = null,
    brand = null, model = null, year_model = null, engine_type = null, engine_power = null, body_type = null,
    vehicle_height = null, vehicle_length = null, shirt_size = null, category = null, competition_class = null,
    description = null, instagram = null, facebook = null, website = null, photographer = null,
    moderation_note = null, overridden_fields = '{}', arrived_at = null
  where id = p_id and anonymized_at is null;
  if not found then return; end if;
  delete from truck.truck_images where truck_id = p_id;
  update truck.truck_moderation_log set reason = null where truck_id = p_id and reason is not null;
  for v_scope in values ('public_profile'), ('public_registration'), ('photo_use') loop
    perform private.apply_truck_consent(p_id, v_scope, false, null, 'anonymization');
  end loop;
end
$$;

create function truck.anonymize_my_truck(p_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare t truck.trucks;
begin
  select * into t from truck.trucks where id = p_id and owner_id = auth.uid();
  -- Orderarbetet låser positionen före profilen även när en synk pågår.
  perform 1 from ticketing.pretix_order_positions where id = t.position_id for update;
  perform 1 from truck.trucks where id = p_id and owner_id = auth.uid() for update;
  if not found or not private.owns_truck(p_id) then
    raise exception 'Truckprofilen är inte tillgänglig' using errcode = '42501';
  end if;
  update ticketing.pretix_order_positions set attendee_name = null, attendee_email = null where id = t.position_id;
  delete from ticketing.pretix_position_answers where position_id = t.position_id;
  perform private.anonymize_truck(p_id);
end
$$;

create function private.anonymize_pretix_order(p_order uuid)
returns void language plpgsql set search_path = '' as $$
declare v_id uuid;
begin
  update ticketing.pretix_orders set name = null, email = null, anonymized_at = clock_timestamp()
    where id = p_order and anonymized_at is null;
  if not found then return; end if;
  update ticketing.pretix_order_positions set attendee_name = null, attendee_email = null where order_id = p_order;
  delete from ticketing.pretix_position_answers a using ticketing.pretix_order_positions p
    where p.order_id = p_order and a.position_id = p.id;
  for v_id in
    select t.id from truck.trucks t join ticketing.pretix_order_positions p on p.id = t.position_id
    where p.order_id = p_order order by p.id
  loop
    perform private.anonymize_truck(v_id);
  end loop;
end
$$;

create table ticketing.pretix_order_tombstones (
  pretix_event_id uuid not null references ticketing.pretix_events(id) on delete cascade,
  order_code text not null check (order_code ~ '^[A-Z0-9]{1,32}$'),
  observed_at timestamptz not null,
  primary key (pretix_event_id, order_code)
);
alter table ticketing.pretix_order_tombstones enable row level security;

create function ticketing.pretix_tombstone_order(p_event uuid, p_code text, p_captured_at timestamptz)
returns boolean language plpgsql security definer set search_path = '' as $$
declare v_id uuid;
begin
  if p_captured_at is null then raise exception 'Observationstid krävs' using errcode = '22023'; end if;
  perform 1 from ticketing.pretix_events where id = p_event and sync_enabled for no key update;
  if not found then return false; end if;
  if exists (select 1 from ticketing.pretix_orders where pretix_event_id = p_event
    and pretix_order_id = p_code and pretix_last_modified > p_captured_at) then return false; end if;
  insert into ticketing.pretix_order_tombstones(pretix_event_id, order_code, observed_at)
  values (p_event, p_code, p_captured_at) on conflict do nothing;
  if not found then return false; end if;
  update ticketing.pretix_orders set deleted_in_pretix_at = p_captured_at, status_code = 'c'
  where pretix_event_id = p_event and pretix_order_id = p_code returning id into v_id;
  if v_id is not null then perform private.anonymize_pretix_order(v_id); end if;
  return true;
end
$$;

-- Operatören anger beslutad gallringsgräns. Funktionen arbetar i begränsade batcher.
create function ticketing.pretix_purge_pii(p_event uuid, p_event_ended_before timestamptz, p_limit integer default 250)
returns integer language plpgsql security definer set search_path = '' as $$
declare
  v_id uuid;
  v_count integer := 0;
begin
  if p_event_ended_before is null or p_event_ended_before > now() or p_limit is null or p_limit not between 1 and 1000 then
    raise exception 'Ogiltig gallringsgräns' using errcode = '22023';
  end if;
  perform 1 from ticketing.pretix_events e join core.events c on c.id = e.event_id
    where e.id = p_event and c.ends_at < p_event_ended_before for no key update of e;
  if not found then return 0; end if;
  insert into ticketing.integration_sync_state as s(pretix_event_id, key, value)
  values (p_event, 'pii_purged', 'true') on conflict (pretix_event_id, key) do nothing;
  for v_id in select id from ticketing.pretix_orders
    where pretix_event_id = p_event and anonymized_at is null order by id limit p_limit
  loop
    perform private.anonymize_pretix_order(v_id);
    v_count := v_count + 1;
  end loop;
  return v_count;
end
$$;

-- Avtalets fastställda biljetttak matas in per motpart och Pretix-event. Motparts-ID
-- är ett externt domän-ID så att migrationen kan köras direkt på grundschemat.
create table ticketing.ticket_grant_limits (
  pretix_event_id uuid not null references ticketing.pretix_events(id) on delete cascade,
  counterpart_type text not null check (counterpart_type in ('sponsor_agreement','artist','schedule_person','manual')),
  counterpart_id uuid not null,
  included_tickets integer not null check (included_tickets >= 0),
  primary key (pretix_event_id, counterpart_type, counterpart_id)
);

create table ticketing.ticket_grants (
  id uuid primary key default gen_random_uuid(),
  pretix_event_id uuid not null,
  kind text not null check (kind in ('sponsor','artist','staff','press','guest','other')),
  counterpart_type text not null,
  counterpart_id uuid not null,
  pretix_item_id bigint not null,
  quantity integer not null check (quantity > 0),
  method text not null check (method in ('voucher','order')),
  recipient_name text,
  recipient_email text,
  pretix_voucher_id bigint,
  pretix_order_code text,
  status text not null default 'planned' check (status in (
    'planned','requested','approved','issued','partially_redeemed','redeemed','revoked','failed')),
  idempotency_key text not null unique,
  requested_by uuid references core.profiles(id),
  approved_by uuid references core.profiles(id),
  override_reason text,
  created_at timestamptz not null default now(),
  issued_at timestamptz,
  check (kind <> 'sponsor' or counterpart_type = 'sponsor_agreement'),
  check (num_nonnulls(pretix_voucher_id, pretix_order_code) <= 1),
  check (status not in ('approved','issued','partially_redeemed','redeemed')
    or (requested_by is not null and approved_by is not null and requested_by <> approved_by)),
  foreign key (pretix_event_id, counterpart_type, counterpart_id) references ticketing.ticket_grant_limits,
  foreign key (pretix_event_id, pretix_item_id) references ticketing.pretix_items
);
create index ticket_grants_cap on ticketing.ticket_grants(pretix_event_id, counterpart_type, counterpart_id);

create function private.guard_ticket_grant()
returns trigger language plpgsql set search_path = '' as $$
declare
  v_limit integer;
  v_existing bigint;
begin
  if tg_op = 'UPDATE' and (new.pretix_event_id, new.counterpart_type, new.counterpart_id)
    is distinct from (old.pretix_event_id, old.counterpart_type, old.counterpart_id) then
    raise exception 'En biljetttilldelning kan inte flyttas till en annan motpart' using errcode = '22023';
  end if;
  select included_tickets into v_limit from ticketing.ticket_grant_limits
  where pretix_event_id = new.pretix_event_id and counterpart_type = new.counterpart_type
    and counterpart_id = new.counterpart_id for update;
  if new.status not in ('approved','issued','partially_redeemed','redeemed') then return new; end if;
  select coalesce(sum(quantity), 0) into v_existing from ticketing.ticket_grants
  where pretix_event_id = new.pretix_event_id and counterpart_type = new.counterpart_type
    and counterpart_id = new.counterpart_id and id <> new.id
    and status in ('approved','issued','partially_redeemed','redeemed') and override_reason is null;
  if new.override_reason is not null and btrim(new.override_reason) = '' then
    raise exception 'Undantag kräver en motivering' using errcode = '22023';
  end if;
  if v_existing + new.quantity > v_limit and new.override_reason is null then
    raise exception 'Tilldelningen överskrider avtalat biljetttak' using errcode = '23514';
  end if;
  return new;
end
$$;
create trigger ticket_grants_guard before insert or update on ticketing.ticket_grants
  for each row execute function private.guard_ticket_grant();

create function private.guard_ticket_grant_limit()
returns trigger language plpgsql set search_path = '' as $$
begin
  if new.included_tickets < old.included_tickets and new.included_tickets < (
    select coalesce(sum(quantity), 0) from ticketing.ticket_grants
    where pretix_event_id = old.pretix_event_id and counterpart_type = old.counterpart_type
      and counterpart_id = old.counterpart_id and override_reason is null
      and status in ('approved','issued','partially_redeemed','redeemed')
  ) then
    raise exception 'Biljetttaket kan inte understiga redan godkända tilldelningar' using errcode = '23514';
  end if;
  return new;
end
$$;
create trigger ticket_grant_limits_guard before update of included_tickets on ticketing.ticket_grant_limits
  for each row execute function private.guard_ticket_grant_limit();

create function ticketing.approve_ticket_grant(p_id uuid, p_override_reason text default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  g ticketing.ticket_grants;
  v_event uuid;
begin
  select * into g from ticketing.ticket_grants where id = p_id for update;
  select event_id into v_event from ticketing.pretix_events where id = g.pretix_event_id;
  if not found or not core.has_permission('ticketing.write', v_event)
    or g.requested_by is null or g.requested_by = auth.uid() then
    raise exception 'Tilldelningen måste godkännas av en annan behörig användare' using errcode = '42501';
  end if;
  if g.status = 'approved' then return g.id; end if;
  if g.status not in ('planned','requested') then
    raise exception 'Tilldelningen kan inte godkännas i sitt nuvarande läge' using errcode = '22023';
  end if;
  update ticketing.ticket_grants set status = 'approved', approved_by = auth.uid(),
    override_reason = private.truck_text(p_override_reason, 500) where id = g.id;
  insert into ticketing.admin_actions(pretix_event_id, actor_user_id, action, target)
  values (g.pretix_event_id, auth.uid(), 'approve_ticket_grant', g.id::text);
  return g.id;
end
$$;

-- Publik kapacitet beräknas för ett köpval i taget. Minsta tillämpliga kvot
-- begränsar valet. Produktstatus sammanfattar valen utan att summera delade kvoter.
create view ticketing.product_availability as
with choices as (
  select i.pretix_event_id, i.pretix_item_id, v.pretix_variation_id, v.name, v.price
  from ticketing.pretix_items i join ticketing.pretix_item_variations v
    using (pretix_event_id, pretix_item_id)
  where v.active
  union all
  select i.pretix_event_id, i.pretix_item_id, null, null, null
  from ticketing.pretix_items i
  where not exists (select 1 from ticketing.pretix_item_variations v where
    v.pretix_event_id = i.pretix_event_id and v.pretix_item_id = i.pretix_item_id)
), quotas as (
  select c.*, a.remaining, a.measured_at,
    case when a.sold_out then 'sold_out'
      when a.quota_count = 0 or a.uncertain then 'unknown'
      when a.few_left then 'few_left' else 'available' end as sale_status
  from choices c
  left join ticketing.ticket_display_settings s using (pretix_event_id)
  cross join lateral (
    select count(*) as quota_count, min(q.availability_synced_at) as measured_at,
      min(case when q.closed or not q.available then 0 else q.available_number end) as remaining,
      bool_or(fresh and (q.closed or not q.available or (q.available and q.available_number = 0))) as sold_out,
      bool_or(not fresh or (not q.closed and
        (q.available is null or (q.available and q.size is not null and q.available_number is null)))) as uncertain,
      bool_or(q.available_number <= coalesce(s.few_left_absolute, 25) or
        q.available_number::bigint * 100 <= q.size::bigint * coalesce(s.few_left_percent, 10)) as few_left
    from ticketing.pretix_quotas q
    cross join lateral (select coalesce(q.availability_synced_at >= now() - interval '2 minutes', false) as fresh) f
    where q.pretix_event_id = c.pretix_event_id and (
      c.pretix_item_id = any(q.item_ids) or c.pretix_variation_id = any(q.variation_ids))
  ) a
)
select * from quotas;

-- Vyernas ägare läser basraderna och exponerar endast det publika urvalet.
create view pub.ticket_products as
select e.event_id, i.pretix_event_id, i.pretix_item_id, i.name, i.description, i.category_name,
  i.default_price, i.currency, i.sort_order, i.badge, i.max_per_order, e.shop_url,
  e.presale_start, e.presale_end, i.available_from, i.available_until,
  coalesce(s.countdown_lead_hours, 72) as countdown_lead_hours,
  case when now() < greatest(e.presale_start, i.available_from) then 'not_started'
    when not e.is_live then 'not_live'
    when now() >= least(e.presale_end, i.available_until) then 'ended'
    when a.available then 'available'
    when a.few_left then 'few_left'
    when a.unknown or a.choice_count = 0 then 'unknown'
    else 'sold_out' end as sale_status,
  a.measured_at as availability_synced_at,
  case when s.show_exact_remaining and a.choice_count = 1 and not a.unknown and e.is_live
    and (greatest(e.presale_start, i.available_from) is null or now() >= greatest(e.presale_start, i.available_from))
    and (least(e.presale_end, i.available_until) is null or now() < least(e.presale_end, i.available_until))
    then a.remaining end as remaining,
  coalesce(a.variations, '[]'::jsonb) as variations
from ticketing.pretix_items i
join ticketing.pretix_events e on e.id = i.pretix_event_id
join core.events ce on ce.id = e.event_id
left join ticketing.ticket_display_settings s on s.pretix_event_id = e.id
cross join lateral (
  select count(*) as choice_count, min(v.remaining) as remaining, min(v.measured_at) as measured_at,
    bool_or(v.sale_status = 'available') as available, bool_or(v.sale_status = 'few_left') as few_left,
    bool_or(v.sale_status = 'unknown') as unknown,
    jsonb_agg(jsonb_build_object('id', v.pretix_variation_id, 'name', v.name, 'price', v.price,
      'sale_status', case when now() < greatest(e.presale_start, i.available_from) then 'not_started'
        when not e.is_live then 'not_live' when now() >= least(e.presale_end, i.available_until) then 'ended'
        else v.sale_status end,
      'remaining', case when s.show_exact_remaining and v.sale_status <> 'unknown' and e.is_live
        and (greatest(e.presale_start, i.available_from) is null or now() >= greatest(e.presale_start, i.available_from))
        and (least(e.presale_end, i.available_until) is null or now() < least(e.presale_end, i.available_until))
        then v.remaining end) order by v.pretix_variation_id)
      filter (where v.pretix_variation_id is not null) as variations
  from ticketing.product_availability v
  where v.pretix_event_id = i.pretix_event_id and v.pretix_item_id = i.pretix_item_id
) a
where i.public_listed and i.active and not i.hidden and not i.require_voucher
  and i.role not in ('ticket_staff','ticket_sponsor','ticket_artist','ticket_press')
  and e.mode = 'live' and not e.testmode and ce.stage <> 'draft';

create view pub.ticket_availability as
select event_id, pretix_event_id, pretix_item_id, sale_status, availability_synced_at, remaining
from pub.ticket_products;

create view pub.trucks as
select t.id, t.event_id, t.truck_number, t.company, t.driver_name, t.country, t.city, t.brand, t.model,
  t.year_model, t.engine_type, t.engine_power, t.body_type, t.category, t.competition_class,
  t.description, t.instagram, t.facebook, t.website, t.photographer, t.area,
  case when t.public_registration then t.reg_number end as reg_number,
  (select i.public_url from truck.truck_images i
    where i.truck_id = t.id order by i.is_main desc, i.created_at, i.id limit 1) as main_image_url
from truck.trucks t
join core.events ce on ce.id = t.event_id and ce.stage <> 'draft'
where t.status = 'approved' and t.is_public and t.public_consent and t.anonymized_at is null
  and (t.source = 'manual' or exists (
    select 1 from ticketing.pretix_order_positions p
    join ticketing.pretix_orders o on o.id = p.order_id
    join ticketing.pretix_events e on e.id = o.pretix_event_id
    join ticketing.pretix_items i on i.pretix_event_id = p.pretix_event_id and i.pretix_item_id = p.item_id
    where p.id = t.position_id and e.mode = 'live' and not e.testmode and i.role = 'ticket_vehicle'
      and not o.testmode and o.anonymized_at is null and o.deleted_in_pretix_at is null
      and o.status_code in ('n','p') and not o.require_approval
      and not p.canceled and not p.missing_in_pretix and not p.blocked));

create view ticketing.sponsor_ticket_overview with (security_invoker = true) as
select g.pretix_event_id, g.counterpart_id as sponsor_agreement_id,
  sum(g.quantity) filter (where g.status in ('approved','issued','partially_redeemed','redeemed')) as granted,
  coalesce(sum(v.redeemed), 0) as redeemed_vouchers,
  count(o.id) filter (where g.method = 'order' and o.status_code = 'p' and not o.testmode) as issued_orders
from ticketing.ticket_grants g
left join ticketing.pretix_vouchers v using (pretix_event_id, pretix_voucher_id)
left join ticketing.pretix_orders o on o.pretix_event_id = g.pretix_event_id and o.pretix_order_id = g.pretix_order_code
where g.kind = 'sponsor' group by g.pretix_event_id, g.counterpart_id;

create view ticketing.integration_health as
select e.id as pretix_event_id, e.event_id, e.sync_enabled,
  j.oldest_pending_at, coalesce(j.dead_jobs, 0) as dead_jobs,
  j.last_poll_at, e.last_quota_sync_at, j.last_checkin_refresh_at,
  w.last_webhook_at, l.last_poll_change_at, l.p95_job_ms, l.rate_limited_share, l.last_auth_error_at, l.last_auth_success_at,
  r.ok as last_reconcile_ok, r.at as last_reconcile_at,
  t.pending_trucks, t.oldest_pending_truck_at
from ticketing.pretix_events e
cross join lateral (
  select min(run_after) filter (where status = 'pending') as oldest_pending_at,
    count(*) filter (where status = 'dead' and requeued_at is null) as dead_jobs,
    max(finished_at) filter (where status = 'done' and kind = 'poll_orders') as last_poll_at,
    max(finished_at) filter (where status = 'done' and kind = 'refresh_checkin_stats') as last_checkin_refresh_at
  from ticketing.integration_jobs where pretix_event_id = e.id
) j
cross join lateral (
  select max(received_at) as last_webhook_at
  from ticketing.integration_webhook_events where pretix_event_id = e.id
) w
cross join lateral (
  select percentile_cont(0.95) within group (order by duration_ms)
      filter (where kind like 'job.%') as p95_job_ms,
    avg((http_status = 429)::integer) filter (where http_status is not null) as rate_limited_share,
    max(at) filter (where kind = 'poll.changed') as last_poll_change_at,
    max(at) filter (where kind = 'pretix.http' and http_status in (401,403)) as last_auth_error_at,
    max(at) filter (where kind = 'pretix.http' and http_status between 200 and 299) as last_auth_success_at
  from ticketing.integration_log where pretix_event_id = e.id and at >= now() - interval '1 day'
) l
left join lateral (
  select ok, at from ticketing.sync_reconciliation_runs where pretix_event_id = e.id order by at desc limit 1
) r on true
cross join lateral (
  select count(*) as pending_trucks, min(updated_at) as oldest_pending_truck_at
  from truck.trucks where pretix_event_id = e.id and status = 'pending_approval'
) t;

create function ticketing.get_integration_health(p_event uuid)
returns setof ticketing.integration_health language sql stable security definer set search_path = '' as $$
  select h.* from ticketing.integration_health h where h.pretix_event_id = p_event
    and core.has_permission('ticketing.read', h.event_id)
$$;

create function ticketing.integration_health_alerts()
returns setof ticketing.integration_alerts language plpgsql set search_path = '' as $$
begin
  with conditions as (
    select h.pretix_event_id, rule.key, rule.severity, e.sync_enabled and rule.active as active
    from ticketing.integration_health h
    join ticketing.pretix_events e on e.id = h.pretix_event_id
    join core.events c on c.id = e.event_id
    cross join lateral (select e.is_live and e.mode = 'live' and not e.testmode
      and (e.presale_start is null or now() >= e.presale_start)
      and (e.presale_end is null or now() < e.presale_end) as on_sale) sale
    cross join lateral (values
      ('queue.stale','high', h.oldest_pending_at < now() - interval '5 minutes'),
      ('jobs.dead','high', h.dead_jobs > 0),
      ('pretix.auth','critical', h.last_auth_error_at > coalesce(h.last_auth_success_at, '-infinity')),
      ('quota.stale','high', sale.on_sale and coalesce(h.last_quota_sync_at, '-infinity') < now() - interval '2 minutes'),
      ('poll.stale','high', sale.on_sale and coalesce(h.last_poll_at, '-infinity') < now() - interval '15 minutes'),
      ('webhook.silent','medium', h.last_poll_change_at >= now() - interval '30 minutes'
        and coalesce(h.last_webhook_at, '-infinity') < now() - interval '30 minutes'),
      ('reconcile.drift','medium', h.last_reconcile_ok is false),
      ('checkin.stale','high', now() between c.starts_at and c.ends_at
        and coalesce(h.last_checkin_refresh_at, '-infinity') < now() - interval '90 seconds'),
      ('moderation.backlog','low', h.oldest_pending_truck_at < now() - interval '48 hours')
    ) as rule(key, severity, active)
  ), opened as (
    insert into ticketing.integration_alerts as a (pretix_event_id, key, severity)
    select pretix_event_id, key, severity from conditions where active
    on conflict (pretix_event_id, key) do update set severity = excluded.severity,
      opened_at = excluded.opened_at, resolved_at = null, last_sent_at = null where a.resolved_at is not null
  )
  update ticketing.integration_alerts a set resolved_at = now() from conditions c
  where a.pretix_event_id = c.pretix_event_id and a.key = c.key and c.active is not true and a.resolved_at is null;
  return query select * from ticketing.integration_alerts where resolved_at is null and last_sent_at is null;
end
$$;

-- Hjälpare för barnrader vars event eller ägande härleds via ordern.
create function private.can_read_position(p_order uuid, p_attendee_email text, p_missing boolean)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from ticketing.pretix_orders o join ticketing.pretix_events e on e.id = o.pretix_event_id
    where o.id = p_order and (
      core.has_permission('ticketing.read', e.event_id)
      or (not p_missing and e.mode = 'live' and not e.testmode and not o.testmode
        and o.deleted_in_pretix_at is null and o.anonymized_at is null
        and ticketing.verified_email() in (o.email_normalized, nullif(lower(btrim(p_attendee_email)), '')))
    )
  )
$$;

create function private.can_read_order(p_order uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from ticketing.pretix_orders o join ticketing.pretix_events e on e.id = o.pretix_event_id
    where o.id = p_order and core.has_permission('ticketing.read', e.event_id)
  )
$$;

create function private.can_read_pretix_event(p_event uuid, p_permission text)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from ticketing.pretix_events e
    where e.id = p_event and core.has_permission(p_permission, e.event_id))
$$;

create function ticketing.request_ticket_grant(
  p_event uuid, p_kind text, p_counterpart_type text, p_counterpart_id uuid,
  p_item bigint, p_quantity integer, p_method text, p_idempotency_key text,
  p_recipient_name text default null, p_recipient_email text default null
)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  g ticketing.ticket_grants;
  v_id uuid;
begin
  if not private.can_read_pretix_event(p_event, 'ticketing.write') then
    raise exception 'Eventet är inte tillgängligt för tilldelning' using errcode = '42501';
  end if;
  if p_idempotency_key is null or p_idempotency_key !~ '^[A-Za-z0-9:_-]{1,160}$'
    or p_kind is null or p_method is null or p_quantity is null or p_quantity < 1 then
    raise exception 'Ogiltig biljetttilldelning' using errcode = '22023';
  end if;
  insert into ticketing.ticket_grants(pretix_event_id, kind, counterpart_type, counterpart_id, pretix_item_id,
    quantity, method, idempotency_key, requested_by, recipient_name, recipient_email, status)
  values (p_event, p_kind, p_counterpart_type, p_counterpart_id, p_item, p_quantity, p_method, p_idempotency_key,
    auth.uid(), nullif(btrim(left(p_recipient_name, 200)), ''), nullif(btrim(left(p_recipient_email, 320)), ''), 'requested')
  on conflict (idempotency_key) do nothing returning id into v_id;
  if found then
    insert into ticketing.admin_actions(pretix_event_id, actor_user_id, action, target)
    values (p_event, auth.uid(), 'request_ticket_grant', v_id::text);
    return v_id;
  end if;
  select * into g from ticketing.ticket_grants where idempotency_key = p_idempotency_key;
  if (g.pretix_event_id, g.kind, g.counterpart_type, g.counterpart_id, g.pretix_item_id, g.quantity, g.method,
      g.requested_by, g.recipient_name, g.recipient_email) is distinct from
     (p_event, p_kind, p_counterpart_type, p_counterpart_id, p_item, p_quantity, p_method, auth.uid(),
      nullif(btrim(left(p_recipient_name, 200)), ''), nullif(btrim(left(p_recipient_email, 320)), '')) then
    raise exception 'Tilldelningens idempotensnyckel används redan' using errcode = '22023';
  end if;
  return g.id;
end
$$;

insert into core.permissions (key, description) values
  ('ticketing.checkin.read', 'Se aggregerad incheckningsstatistik')
on conflict (key) do nothing;
insert into core.role_permissions (role_id, permission_key)
select id, 'ticketing.checkin.read' from core.roles where key in ('staff_manager','ticket_admin','event_admin')
on conflict do nothing;

create function ticketing.checkin_timeseries(
  p_event uuid, p_from timestamptz, p_to timestamptz, p_bucket interval default '5 minutes'
)
returns table(bucket_at timestamptz, entries bigint, exits bigint)
language plpgsql stable security definer set search_path = '' as $$
begin
  if not (private.can_read_pretix_event(p_event, 'ticketing.checkin.read')
    or private.can_read_pretix_event(p_event, 'ticketing.read')) then
    raise exception 'Statistiken är inte tillgänglig' using errcode = '42501';
  end if;
  if p_from is null or p_to is null or p_to <= p_from or p_to > p_from + interval '31 days'
     or p_bucket is null or p_bucket not between interval '1 minute' and interval '1 day'
     or extract(year from p_bucket) <> 0 or extract(month from p_bucket) <> 0 then
    raise exception 'Ogiltigt tidsintervall' using errcode = '22023';
  end if;
  return query
    select date_bin(p_bucket, c.occurred_at, p_from) as bucket_at,
      count(*) filter (where c.type = 'entry'), count(*) filter (where c.type = 'exit')
    from ticketing.pretix_checkins c
    join ticketing.pretix_order_positions p on p.id = c.position_id
    join ticketing.pretix_orders o on o.id = p.order_id
    join ticketing.pretix_events e on e.id = c.pretix_event_id
    where c.pretix_event_id = p_event and c.occurred_at >= p_from and c.occurred_at < p_to
      and e.mode = 'live' and not e.testmode and not o.testmode and o.deleted_in_pretix_at is null
    group by 1 order by 1;
end
$$;

do $$
declare v_table text;
begin
  foreach v_table in array array['pretix_events','pretix_items','pretix_item_variations','pretix_quotas',
    'ticket_display_settings','pretix_orders','pretix_order_positions','pretix_position_answers',
    'pretix_question_allowlist','pretix_payments','pretix_refunds','pretix_checkin_lists','pretix_checkins',
    'checkin_stats_current','pretix_vouchers','ticket_grants','ticket_grant_limits','integration_jobs',
    'integration_webhook_events','integration_log','integration_sync_state','sync_reconciliation_runs',
    'integration_alerts','admin_actions']
  loop
    execute format('alter table ticketing.%I enable row level security', v_table);
  end loop;
  foreach v_table in array array['pretix_items','pretix_item_variations','pretix_quotas','ticket_display_settings',
    'pretix_question_allowlist','pretix_checkin_lists','pretix_checkins','ticket_grants','ticket_grant_limits']
  loop
    execute format('create policy event_ticket_read on ticketing.%I for select to authenticated
      using ((select private.can_read_pretix_event(pretix_event_id, %L)))', v_table, 'ticketing.read');
  end loop;
  foreach v_table in array array['ticket_display_settings','pretix_question_allowlist','ticket_grant_limits']
  loop
    execute format('create policy event_ticket_write on ticketing.%I for all to authenticated
      using ((select private.can_read_pretix_event(pretix_event_id, %L)))
      with check ((select private.can_read_pretix_event(pretix_event_id, %L)))',
      v_table, 'ticketing.write', 'ticketing.write');
  end loop;
  foreach v_table in array array['trucks','truck_images','truck_consents','truck_moderation_log']
  loop
    execute format('alter table truck.%I enable row level security', v_table);
  end loop;
end
$$;

create policy events_read on ticketing.pretix_events for select to authenticated
  using ((select core.has_permission('ticketing.read', event_id)));
create policy products_configure on ticketing.pretix_items for update to authenticated
  using ((select private.can_read_pretix_event(pretix_event_id, 'ticketing.write')))
  with check ((select private.can_read_pretix_event(pretix_event_id, 'ticketing.write')));
create policy orders_team on ticketing.pretix_orders for select to authenticated
  using ((select private.can_read_pretix_event(pretix_event_id, 'ticketing.read')));
create function private.is_live_pretix_event(p_event uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from ticketing.pretix_events e
    where e.id = p_event and e.mode = 'live' and not e.testmode)
$$;
create policy orders_buyer on ticketing.pretix_orders for select to authenticated
  using (not testmode and deleted_in_pretix_at is null and anonymized_at is null
    and (select private.is_live_pretix_event(pretix_event_id))
    and email_normalized = (select ticketing.verified_email()));
create policy positions_read on ticketing.pretix_order_positions for select to authenticated
  using ((select private.can_read_position(order_id, attendee_email, missing_in_pretix)));
create policy answers_read on ticketing.pretix_position_answers for select to authenticated
  using (exists (select 1 from ticketing.pretix_order_positions p where p.id = position_id));
create policy payments_team on ticketing.pretix_payments for select to authenticated
  using ((select private.can_read_order(order_id)));
create policy refunds_team on ticketing.pretix_refunds for select to authenticated
  using ((select private.can_read_order(order_id)));
create policy vouchers_team on ticketing.pretix_vouchers for select to authenticated
  using ((select private.can_read_pretix_event(pretix_event_id, 'ticketing.read')));
create policy checkin_stats_team on ticketing.checkin_stats_current for select to authenticated
  using ((select private.is_live_pretix_event(pretix_event_id)) and (
    (select private.can_read_pretix_event(pretix_event_id, 'ticketing.checkin.read'))
    or (select private.can_read_pretix_event(pretix_event_id, 'ticketing.read'))));

create policy trucks_read on truck.trucks for select to authenticated
  using ((select private.owns_truck(id)) or (select core.has_permission('truck.moderate', event_id)));
create policy truck_images_read on truck.truck_images for select to authenticated
  using (exists (select 1 from truck.trucks t where t.id = truck_id));
create policy truck_consents_read on truck.truck_consents for select to authenticated
  using (exists (select 1 from truck.trucks t where t.id = truck_id));
create policy truck_moderation_read on truck.truck_moderation_log for select to authenticated
  using (exists (select 1 from truck.trucks t where t.id = truck_id));

-- Endast dessa tre vyer öppnas för allmänheten. Tjänstefunktioner får uttryckliga grants.
revoke all on all tables in schema ticketing, truck from public, anon, authenticated;
revoke all on private.pretix_api_rate_buckets from public, anon, authenticated;
revoke all on pub.ticket_products, pub.ticket_availability, pub.trucks from public, anon, authenticated;
grant select on pub.ticket_products, pub.ticket_availability, pub.trucks to anon, authenticated, service_role;
grant all on all tables in schema ticketing, truck to service_role;
grant select on ticketing.pretix_events, ticketing.pretix_items, ticketing.pretix_item_variations,
  ticketing.pretix_quotas, ticketing.ticket_display_settings, ticketing.pretix_orders,
  ticketing.pretix_order_positions, ticketing.pretix_position_answers, ticketing.pretix_question_allowlist,
  ticketing.pretix_payments, ticketing.pretix_refunds, ticketing.pretix_checkin_lists, ticketing.pretix_checkins,
  ticketing.checkin_stats_current, ticketing.pretix_vouchers, ticketing.ticket_grants, ticketing.ticket_grant_limits,
  ticketing.sponsor_ticket_overview, truck.trucks, truck.truck_images, truck.truck_consents,
  truck.truck_moderation_log to authenticated;
grant update (role, public_listed, badge) on ticketing.pretix_items to authenticated;
grant insert, update, delete on ticketing.ticket_display_settings, ticketing.pretix_question_allowlist,
  ticketing.ticket_grant_limits to authenticated;

revoke all on all functions in schema ticketing, truck from public, anon, authenticated;
grant execute on all functions in schema ticketing, truck to service_role;
grant execute on function ticketing.verified_email(), ticketing.get_integration_health(uuid),
  ticketing.integration_requeue_dead(uuid), ticketing.integration_request_sync(uuid,text,text),
  ticketing.checkin_timeseries(uuid,timestamptz,timestamptz,interval), ticketing.approve_ticket_grant(uuid,text),
  ticketing.request_ticket_grant(uuid,text,text,uuid,bigint,integer,text,text,text,text),
  truck.update_my_truck(uuid,jsonb), truck.claim_my_trucks(), truck.set_my_truck_consent(uuid,text,boolean,text),
  truck.moderate_truck(uuid,text,text), truck.anonymize_my_truck(uuid) to authenticated;
revoke all on function private.owns_truck(uuid), private.truck_ready(truck.trucks), private.guard_truck_state(),
  private.log_truck_status(), private.apply_truck_consent(uuid,text,boolean,text,text),
  private.refresh_truck_readiness(uuid), private.refresh_truck_image_state(), private.truck_text(text,integer),
  private.truck_url(text,boolean), private.truck_answer_mapping(), private.patch_truck(uuid,jsonb,boolean),
  private.sync_order_trucks(uuid), private.anonymize_truck(uuid), private.anonymize_pretix_order(uuid),
  private.guard_ticket_grant(), private.guard_ticket_grant_limit(), private.can_read_position(uuid,text,boolean), private.can_read_order(uuid),
  private.can_read_pretix_event(uuid,text), private.is_live_pretix_event(uuid)
  from public, anon, authenticated;
grant execute on function private.owns_truck(uuid), private.can_read_position(uuid,text,boolean),
  private.can_read_order(uuid), private.can_read_pretix_event(uuid,text), private.is_live_pretix_event(uuid)
  to authenticated;
-- Hjälptriggers körs också vid tjänsterollens egna skrivningar.
grant execute on function private.truck_ready(truck.trucks), private.refresh_truck_readiness(uuid)
  to service_role;
grant select, update on private.pretix_api_rate_buckets to service_role;

do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime' and not puballtables) then
    alter publication supabase_realtime add table ticketing.checkin_stats_current;
  end if;
end
$$;
