-- Sponsorjakt och versionsbaserad publicering. Bygger på core-grundmigrationen.

insert into core.permissions (key, description) values
  ('sponsor.manage', 'Hantera sponsorstadier, paket, leveransmallar och mål');

insert into core.roles (key, name, description, requires_mfa, is_system) values
  ('sponsor_sales', 'Sponsorsäljare', 'Hantera prospekt, affärer och leveranser.', true, true);

insert into core.role_permissions (role_id, permission_key)
select r.id, p.permission
from (values
  ('sponsor_sales','sponsor.read'), ('sponsor_sales','sponsor.write'),
  ('sponsor_manager','sponsor.manage'), ('event_admin','sponsor.manage')
) p(role_key, permission)
join core.roles r on r.key = p.role_key;

create type sponsor.deal_stage as enum
  ('lead', 'contacted', 'dialogue', 'offer_sent', 'negotiation', 'avtal_klart', 'lost', 'on_hold');

create table sponsor.stage_config (
  stage sponsor.deal_stage not null,
  is_renewal boolean not null,
  label text not null,
  probability integer not null check (probability between 0 and 100),
  stale_after_days integer check (stale_after_days > 0),
  sort_order integer not null,
  primary key (stage, is_renewal)
);

insert into sponsor.stage_config (stage, is_renewal, label, probability, stale_after_days, sort_order)
select stage::sponsor.deal_stage, renewal, label, case when renewal then renewed else new end, days, rank
from (values
  ('lead', 'Lead', 5, 40, 14, 10),
  ('contacted', 'Kontaktad', 10, 50, 10, 20),
  ('dialogue', 'Dialog', 30, 65, 14, 30),
  ('offer_sent', 'Offert skickad', 50, 75, 7, 40),
  ('negotiation', 'Förhandling', 70, 85, 7, 50),
  ('avtal_klart', 'Avtal klart', 100, 100, null, 60),
  ('lost', 'Förlorad', 0, 0, null, 70),
  ('on_hold', 'Vilande', 0, 0, null, 80)
) stages(stage, label, new, renewed, days, rank)
cross join (values (false), (true)) renewals(renewal);

create table sponsor.sponsor_companies (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references core.events(id),
  organization_id uuid references core.organizations(id),
  name text not null check (btrim(name) <> ''),
  slug text not null check (slug ~ '^[a-z0-9]+(-[a-z0-9]+)*$' and length(slug) <= 60),
  org_number text,
  kind text not null default 'company'
    check (kind in ('company', 'municipality', 'public_body', 'association', 'person')),
  website text check (website ~* '^https?://[^[:space:]]+$'),
  relationship_owner_id uuid references core.profiles(id),
  internal_note text,
  active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (event_id, id),
  unique (event_id, slug),
  unique (event_id, organization_id)
);

create unique index sponsor_company_org_number
  on sponsor.sponsor_companies (event_id, regexp_replace(org_number, '[^0-9]', '', 'g'))
  where regexp_replace(org_number, '[^0-9]', '', 'g') <> '';

create table sponsor.sponsor_contacts (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null,
  company_id uuid not null,
  name text not null check (btrim(name) <> ''),
  email text,
  phone text,
  contact_role text not null default 'other'
    check (contact_role in ('decision_maker', 'economy', 'marketing', 'operations', 'other')),
  legal_basis text not null
    check (legal_basis in ('legitimate_interest', 'consent', 'contract')),
  do_not_contact boolean not null default false,
  retention_until date,
  anonymized_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (event_id, company_id, id),
  foreign key (event_id, company_id) references sponsor.sponsor_companies(event_id, id),
  check (anonymized_at is null or (email is null and phone is null and do_not_contact))
);

create table sponsor.lead_sources (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references core.events(id),
  name text not null,
  kind text not null check (kind in ('renewal', 'referral', 'volunteer_tip', 'inbound_form',
    'event_onsite', 'outbound', 'directory', 'public_grant', 'import', 'other')),
  unique (event_id, id),
  unique (event_id, name)
);

create table sponsor.lead_tips (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references core.events(id),
  company_name text not null,
  suggestion text,
  submitted_by uuid references core.profiles(id),
  created_at timestamptz not null default now(),
  reviewed_at timestamptz
);

create table sponsor.suppressions (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references core.events(id),
  email text not null check (btrim(email) <> ''),
  reason text not null,
  created_at timestamptz not null default now()
);
create unique index sponsor_suppressions_email
  on sponsor.suppressions (event_id, lower(btrim(email)));

alter table sponsor.tiers add constraint sponsor_tiers_event_id_key unique (event_id, id);

create table sponsor.packages (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references core.events(id),
  code text not null check (code ~ '^[a-z0-9]+(-[a-z0-9]+)*$'),
  name text not null,
  tier_id uuid,
  description text not null default '',
  price_ore bigint check (price_ore >= 0),
  max_count integer check (max_count > 0),
  rank integer not null default 100,
  is_public_listing boolean not null default true,
  account_hint text,
  vat_code text,
  unique (event_id, id),
  unique (event_id, code),
  foreign key (event_id, tier_id) references sponsor.tiers(event_id, id),
  check (not is_public_listing or tier_id is not null)
);

create table sponsor.deliverable_types (
  key text primary key,
  name text not null,
  spec jsonb not null default '{}',
  default_due_days_before_event integer not null default 45 check (default_due_days_before_event >= 0)
);

insert into sponsor.deliverable_types (key, name, spec) values
  ('logo_vector', 'Logotyp för tryck', '{"format":["SVG","PDF","EPS"]}'),
  ('logo_web', 'Logotyp för webben', '{"format":["PNG","WebP"],"min_width":800}'),
  ('blurb', 'Sponsorbeskrivning', '{"language":"sv"}'),
  ('website_url', 'Webbadress', '{}'),
  ('banner_artwork', 'Banderollunderlag', '{}'),
  ('contact_person', 'Kontaktperson under eventet', '{}'),
  ('ticket_recipients', 'Biljettmottagare', '{}'),
  ('social_handle', 'Konto i sociala medier', '{}'),
  ('booth_requirements', 'Monterbehov', '{}'),
  ('publication_consent', 'Godkännande från sponsor', '{}'),
  ('website_listing', 'Sponsor synlig på hemsidan', '{}');

create table sponsor.benefit_catalog (
  key text primary key,
  name text not null,
  category text not null check (category in ('digital', 'physical', 'hospitality', 'exposure_event', 'exclusivity', 'other')),
  delivery_kind text not null check (delivery_kind in ('asset_upload', 'physical_production', 'ticket_allocation', 'manual_task', 'none')),
  deliverable_type_key text references sponsor.deliverable_types(key)
);

insert into sponsor.benefit_catalog values
  ('website_listing', 'Synlighet på hemsidan', 'digital', 'asset_upload', 'logo_web'),
  ('profile_page', 'Partnerpresentation', 'digital', 'asset_upload', 'blurb'),
  ('social', 'Omnämnande i sociala medier', 'digital', 'manual_task', 'social_handle'),
  ('banner', 'Banderoll', 'physical', 'physical_production', 'banner_artwork'),
  ('tickets', 'Biljetter', 'hospitality', 'ticket_allocation', 'ticket_recipients'),
  ('booth', 'Monteryta', 'exposure_event', 'manual_task', 'booth_requirements'),
  ('exclusivity', 'Branschexklusivitet', 'exclusivity', 'none', null);

create table sponsor.package_benefits (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null,
  package_id uuid not null,
  benefit_key text not null references sponsor.benefit_catalog(key),
  quantity integer not null default 1 check (quantity > 0),
  notes text,
  unique (package_id, benefit_key),
  foreign key (event_id, package_id) references sponsor.packages(event_id, id)
);

create table sponsor.deliverable_templates (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null,
  package_id uuid not null,
  type_key text not null references sponsor.deliverable_types(key),
  days_before_event integer check (days_before_event >= 0),
  required_for_publish boolean not null default false,
  unique (package_id, type_key),
  foreign key (event_id, package_id) references sponsor.packages(event_id, id)
);

create table sponsor.placements (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references core.events(id),
  location_id uuid references core.locations(id),
  name text not null,
  unique (event_id, id),
  unique (event_id, name)
);

-- En rad per bokningsbar plats. En exklusiv yta har en enda plats.
create table sponsor.placement_slots (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null,
  placement_id uuid not null,
  slot_no integer not null check (slot_no > 0),
  unique (event_id, id),
  unique (placement_id, slot_no),
  foreign key (event_id, placement_id) references sponsor.placements(event_id, id)
);

create table sponsor.sponsor_goals (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null unique references core.events(id),
  cash_target_ore bigint not null check (cash_target_ore >= 0),
  in_kind_target_ore bigint not null default 0 check (in_kind_target_ore >= 0)
);

create table sponsor.sponsor_deals (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null,
  company_id uuid not null,
  package_id uuid,
  contact_id uuid,
  lead_source_id uuid,
  owner_id uuid references core.profiles(id),
  stage sponsor.deal_stage not null default 'lead',
  kind text not null default 'cash' check (kind in ('cash', 'in_kind', 'mixed', 'grant')),
  is_renewal boolean not null default false,
  qualification text,
  next_step text,
  next_step_due timestamptz,
  last_activity_at timestamptz,
  lost_reason text check (lost_reason in ('price','no_budget','timing','chose_other_event',
    'no_response','not_a_fit','internal_policy','other')),
  resume_on date,
  expected_close_on date,
  needs_attention text check (needs_attention = 'deal_reverted'),
  manual_evidence_path text check (btrim(manual_evidence_path) <> ''),
  cash_ore bigint not null default 0 check (cash_ore >= 0),
  in_kind_ore bigint not null default 0 check (in_kind_ore >= 0),
  fulfilment_status text not null default 'not_started' check (fulfilment_status in
    ('not_started','onboarding','awaiting_assets','ready','live','delivered','reported')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (event_id, id),
  foreign key (event_id, company_id) references sponsor.sponsor_companies(event_id, id),
  foreign key (event_id, company_id, contact_id) references sponsor.sponsor_contacts(event_id, company_id, id),
  foreign key (event_id, lead_source_id) references sponsor.lead_sources(event_id, id),
  foreign key (event_id, package_id) references sponsor.packages(event_id, id),
  check (stage not in ('contacted','dialogue','offer_sent','negotiation')
    or (next_step_due is not null and nullif(btrim(next_step), '') is not null)),
  check (stage <> 'lost' or lost_reason is not null),
  check (stage <> 'on_hold' or resume_on is not null)
);

create unique index sponsor_one_open_deal on sponsor.sponsor_deals (event_id, company_id)
  where stage not in ('avtal_klart', 'lost');
create unique index sponsor_one_won_deal on sponsor.sponsor_deals (event_id, company_id)
  where stage = 'avtal_klart';
create index sponsor_deals_pipeline on sponsor.sponsor_deals (event_id, stage, owner_id);

create table sponsor.sponsor_activities (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null,
  deal_id uuid not null,
  kind text not null check (kind in ('call','email_out','email_in','meeting','sms','note','stage_change','system')),
  outcome text check (outcome in ('reached','no_answer','left_message','positive','negative','neutral')),
  summary text not null,
  occurred_at timestamptz not null default now(),
  actor_id uuid default auth.uid() references core.profiles(id) on delete set null,
  foreign key (event_id, deal_id) references sponsor.sponsor_deals(event_id, id)
);
create index sponsor_activities_recent on sponsor.sponsor_activities (deal_id, occurred_at desc);

create table sponsor.deal_stage_history (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null,
  deal_id uuid not null,
  previous_stage sponsor.deal_stage,
  stage sponsor.deal_stage not null,
  changed_by uuid references core.profiles(id) on delete set null,
  changed_at timestamptz not null default now(),
  foreign key (event_id, deal_id) references sponsor.sponsor_deals(event_id, id)
);

create table sponsor.sponsor_tasks (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null,
  deal_id uuid not null,
  kind text not null check (kind in
    ('followup','send_offer','send_agreement','chase_assets','invoice','renewal','production','other')),
  title text not null,
  owner_id uuid references core.profiles(id),
  due_at timestamptz not null,
  snoozed_until timestamptz,
  done_at timestamptz,
  rule_key text,
  unique (deal_id, rule_key),
  foreign key (event_id, deal_id) references sponsor.sponsor_deals(event_id, id)
);
create index sponsor_tasks_open on sponsor.sponsor_tasks (event_id, owner_id, due_at) where done_at is null;

create table sponsor.deal_items (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null,
  deal_id uuid not null,
  benefit_key text references sponsor.benefit_catalog(key),
  placement_slot_id uuid unique,
  label text not null,
  quantity integer not null default 1 check (quantity > 0),
  unit_price_ore bigint not null default 0,
  notes text,
  foreign key (event_id, deal_id) references sponsor.sponsor_deals(event_id, id),
  foreign key (event_id, placement_slot_id) references sponsor.placement_slots(event_id, id),
  check (placement_slot_id is null or quantity = 1),
  check (unit_price_ore >= 0 or nullif(btrim(notes), '') is not null)
);

create table sponsor.deal_deliverables (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null,
  deal_id uuid not null,
  type_key text not null references sponsor.deliverable_types(key),
  status text not null default 'missing' check (status in
    ('missing','requested','received','in_review','approved','rejected','published')),
  required_for_publish boolean not null default false,
  due_on date,
  asset_path text,
  text_value text,
  reject_reason text,
  requested_at timestamptz,
  last_reminded_at timestamptz,
  received_at timestamptz,
  approved_at timestamptz,
  approved_by uuid references core.profiles(id),
  unique (deal_id, type_key),
  foreign key (event_id, deal_id) references sponsor.sponsor_deals(event_id, id),
  check (status <> 'rejected' or nullif(btrim(reject_reason), '') is not null)
);

create table sponsor.terms_versions (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references core.events(id),
  version integer not null check (version > 0),
  body_md text not null,
  created_at timestamptz not null default now(),
  unique (event_id, id),
  unique (event_id, version)
);

create table sponsor.offers (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null,
  deal_id uuid not null,
  version integer not null check (version > 0),
  status text not null default 'draft' check (status in
    ('draft','pending_approval','sent','viewed','accepted','declined','expired','superseded')),
  snapshot jsonb not null check (jsonb_typeof(snapshot) = 'object'),
  total_ex_vat_ore bigint not null check (total_ex_vat_ore >= 0),
  vat_ore bigint not null check (vat_ore >= 0),
  terms_version_id uuid,
  valid_until date,
  sent_at timestamptz,
  accepted_at timestamptz,
  accepted_by uuid references core.profiles(id),
  evidence_path text,
  unique (event_id, deal_id, id),
  unique (deal_id, version),
  foreign key (event_id, deal_id) references sponsor.sponsor_deals(event_id, id),
  foreign key (event_id, terms_version_id) references sponsor.terms_versions(event_id, id),
  check (status not in ('sent','viewed','accepted') or sent_at is not null),
  check (status <> 'accepted' or (accepted_at is not null and accepted_by is not null
    and nullif(btrim(evidence_path), '') is not null))
);

create table sponsor.agreements (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null,
  deal_id uuid not null,
  offer_id uuid,
  status text not null default 'draft' check (status in ('draft','sent','signed','void')),
  signed_at timestamptz,
  signed_file_path text,
  notes text,
  unique (deal_id),
  foreign key (event_id, deal_id) references sponsor.sponsor_deals(event_id, id),
  foreign key (event_id, deal_id, offer_id) references sponsor.offers(event_id, deal_id, id),
  check (status <> 'signed' or (signed_at is not null and nullif(btrim(signed_file_path), '') is not null))
);

create table sponsor.invoices (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null,
  deal_id uuid not null,
  seq integer not null default 1 check (seq > 0),
  status text not null default 'draft' check (status in
    ('draft','ready_for_export','exported','sent','partially_paid','paid','overdue','credited','written_off')),
  due_on date,
  external_system text,
  external_invoice_id text,
  external_invoice_no text,
  payment_reference text,
  created_at timestamptz not null default now(),
  unique (event_id, id),
  unique (deal_id, seq),
  unique (external_system, external_invoice_id),
  foreign key (event_id, deal_id) references sponsor.sponsor_deals(event_id, id)
);

create table sponsor.invoice_lines (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null,
  invoice_id uuid not null,
  label text not null,
  quantity numeric not null default 1 check (quantity > 0),
  unit_price_ore bigint not null,
  vat_rate numeric(4,3) not null check (vat_rate between 0 and 1),
  account_hint text,
  cost_center text,
  foreign key (event_id, invoice_id) references sponsor.invoices(event_id, id)
);

create table sponsor.payments (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null,
  invoice_id uuid not null,
  amount_ore bigint not null check (amount_ore > 0),
  paid_on date not null,
  external_reference text,
  unique (invoice_id, external_reference),
  foreign key (event_id, invoice_id) references sponsor.invoices(event_id, id)
);

create table sponsor.accounting_sync_log (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null,
  invoice_id uuid not null,
  idempotency_key text not null,
  direction text not null check (direction in ('out','in')),
  status text not null check (status in ('pending','completed','failed')),
  created_at timestamptz not null default now(),
  unique (event_id, direction, idempotency_key),
  foreign key (event_id, invoice_id) references sponsor.invoices(event_id, id)
);

create table sponsor.message_templates (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references core.events(id),
  key text not null,
  version integer not null default 1 check (version > 0),
  channel text not null check (channel in ('email','sms','phone')),
  subject text,
  body_md text not null,
  stage_hint sponsor.deal_stage,
  active boolean not null default true,
  unique (event_id, key, version)
);

create table sponsor.import_batches (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references core.events(id),
  source text not null,
  filename text,
  stats jsonb not null default '{}',
  created_at timestamptz not null default now(),
  rolled_back_at timestamptz
);

-- Grundens sponsorskap behålls som eventets publiceringsobjekt. En äldre rad
-- utan deal och godkänd version behöver granskas innan den blir publik.
alter table sponsor.sponsorships
  alter column organization_id drop not null,
  add column deal_id uuid unique,
  add column slug text check (slug ~ '^[a-z0-9]+(-[a-z0-9]+)*$' and length(slug) <= 60),
  add column hidden_at timestamptz,
  add column hidden_reason text,
  add column unpublish_at timestamptz,
  add constraint sponsorships_event_id_key unique (event_id, id),
  add constraint sponsorships_event_slug_key unique (event_id, slug),
  add constraint sponsorships_crm_deal_fk foreign key (event_id, deal_id)
    references sponsor.sponsor_deals(event_id, id),
  add constraint sponsorships_origin_check check (organization_id is not null or deal_id is not null),
  add constraint sponsorships_deal_slug_check check (deal_id is null or slug is not null),
  add constraint sponsorships_hide_reason_check check (hidden_at is null or nullif(btrim(hidden_reason), '') is not null);

create table sponsor.sponsor_settings (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null unique references core.events(id),
  require_four_eyes boolean not null default false
);

create table sponsor.sponsor_logo_versions (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null,
  sponsorship_id uuid not null,
  original_path text not null unique,
  original_mime text not null check (original_mime in ('image/svg+xml','image/png','image/jpeg','image/webp')),
  original_bytes integer not null check (original_bytes between 1 and 10485760),
  original_sha256 text check (original_sha256 ~ '^[a-f0-9]{64}$'),
  public_path text unique,
  public_mime text check (public_mime in ('image/png','image/webp')),
  public_bytes integer check (public_bytes between 1 and 1048576),
  width integer check (width > 0),
  height integer check (height > 0),
  alt_text text,
  status core.publish_status not null default 'draft',
  created_at timestamptz not null default now(),
  published_at timestamptz,
  unique (event_id, sponsorship_id, id),
  foreign key (event_id, sponsorship_id) references sponsor.sponsorships(event_id, id),
  check (original_path ~ ('^events/' || event_id || '/sponsors/' || sponsorship_id || '/[a-zA-Z0-9._-]+$')
     and split_part(original_path, '/', 5) not in ('.', '..')),
  check (public_path is null or public_path =
    ('events/' || event_id || '/sponsors/' || sponsorship_id || '/' || id ||
      case public_mime when 'image/png' then '.png' when 'image/webp' then '.webp' end)),
  check (status <> 'published' or (public_path is not null and public_mime is not null
    and public_bytes is not null and width is not null and height is not null
    and greatest(width, height) >= 300 and nullif(btrim(alt_text), '') is not null))
);

create table cms.sponsor_versions (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null,
  sponsorship_id uuid not null,
  version_no integer not null check (version_no > 0),
  status core.publish_status not null default 'draft',
  review_state text not null default 'draft' check (review_state in ('draft','in_review','approved','rejected','withdrawn')),
  display_name text not null check (btrim(display_name) <> ''),
  tagline text check (char_length(tagline) <= 90),
  description text not null default '' check (char_length(description) <= 6000),
  website text check (website ~* '^https?://[^[:space:]]+$'),
  logo_version_id uuid,
  dark_logo_version_id uuid,
  package_id uuid,
  tier_slug text,
  tier_name text,
  tier_rank integer,
  go_live_at timestamptz,
  published_at timestamptz,
  created_by uuid references core.profiles(id),
  submitted_by uuid references core.profiles(id),
  submitted_at timestamptz,
  reviewed_by uuid references core.profiles(id),
  reviewed_at timestamptz,
  review_comment text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (sponsorship_id, version_no),
  foreign key (event_id, sponsorship_id) references sponsor.sponsorships(event_id, id),
  foreign key (event_id, sponsorship_id, logo_version_id)
    references sponsor.sponsor_logo_versions(event_id, sponsorship_id, id),
  foreign key (event_id, sponsorship_id, dark_logo_version_id)
    references sponsor.sponsor_logo_versions(event_id, sponsorship_id, id),
  foreign key (event_id, package_id) references sponsor.packages(event_id, id),
  check (dark_logo_version_id is null or dark_logo_version_id is distinct from logo_version_id),
  check ((status = 'draft' and review_state in ('draft','in_review','rejected'))
    or (status = 'published' and review_state = 'approved' and go_live_at is not null
      and logo_version_id is not null and tier_slug is not null)
    or (status = 'archived' and review_state = 'withdrawn'))
);

create unique index sponsor_single_open_version
  on cms.sponsor_versions (sponsorship_id) where review_state in ('draft', 'in_review');
create index sponsor_live_versions
  on cms.sponsor_versions (sponsorship_id, version_no desc) where status = 'published';

-- Eventbundna CRM-tabeller delar samma skydd. Historik är skrivbar via trigger.
do $$
declare
  relation regclass;
  write_permission text;
begin
  foreach relation in array array[
    'sponsor.sponsor_companies', 'sponsor.sponsor_contacts', 'sponsor.lead_sources',
    'sponsor.lead_tips', 'sponsor.suppressions', 'sponsor.packages',
    'sponsor.package_benefits', 'sponsor.deliverable_templates', 'sponsor.placements',
    'sponsor.placement_slots', 'sponsor.sponsor_goals', 'sponsor.sponsor_deals',
    'sponsor.sponsor_activities', 'sponsor.deal_stage_history', 'sponsor.sponsor_tasks',
    'sponsor.deal_items', 'sponsor.deal_deliverables', 'sponsor.terms_versions',
    'sponsor.offers', 'sponsor.agreements', 'sponsor.invoices', 'sponsor.invoice_lines',
    'sponsor.payments', 'sponsor.accounting_sync_log', 'sponsor.message_templates',
    'sponsor.import_batches'
  ]::regclass[] loop
    execute format('alter table %s enable row level security', relation);
    execute format('revoke all on table %s from public, anon, authenticated', relation);
    execute format('grant select on table %s to authenticated', relation);
    execute format('create policy sponsor_read on %s for select to authenticated
      using ((select core.has_permission(''sponsor.read'', event_id)))', relation);
    if relation not in ('sponsor.deal_stage_history'::regclass, 'sponsor.sponsor_activities'::regclass) then
      execute format('grant insert, update, delete on table %s to authenticated', relation);
      write_permission := case when relation = any(array[
        'sponsor.packages', 'sponsor.package_benefits', 'sponsor.deliverable_templates',
        'sponsor.placements', 'sponsor.placement_slots', 'sponsor.sponsor_goals',
        'sponsor.terms_versions', 'sponsor.message_templates'
      ]::regclass[]) then 'sponsor.manage' else 'sponsor.write' end;
      execute format('create policy sponsor_write on %s for all to authenticated
        using ((select core.has_permission(%L, event_id)))
        with check ((select core.has_permission(%L, event_id)))', relation, write_permission, write_permission);
    end if;
  end loop;
end;
$$;

do $$
declare
  relation regclass;
begin
  foreach relation in array array[
    'sponsor.stage_config', 'sponsor.benefit_catalog', 'sponsor.deliverable_types'
  ]::regclass[] loop
    execute format('alter table %s enable row level security', relation);
    execute format('revoke all on table %s from public, anon, authenticated', relation);
    execute format('grant select, update on table %s to authenticated', relation);
    execute format('create policy catalog_read on %s for select to authenticated using (true)', relation);
    execute format('create policy catalog_write on %s for update to authenticated
      using ((select core.has_permission(''sponsor.manage'')))
      with check ((select core.has_permission(''sponsor.manage'')))', relation);
  end loop;
end;
$$;

drop policy tiers_write on sponsor.tiers;
create policy tiers_write on sponsor.tiers for all to authenticated
  using ((select core.has_permission('sponsor.manage', event_id)))
  with check ((select core.has_permission('sponsor.manage', event_id)));

grant insert (event_id, deal_id, kind, outcome, summary, occurred_at) on sponsor.sponsor_activities to authenticated;
create policy activities_insert on sponsor.sponsor_activities for insert to authenticated
  with check ((select core.has_permission('sponsor.write', event_id)) and kind not in ('stage_change', 'system'));

alter table sponsor.sponsor_settings enable row level security;
revoke all on sponsor.sponsor_settings from public, anon, authenticated;
grant select, insert, update, delete on sponsor.sponsor_settings to authenticated;
create policy sponsor_settings_read on sponsor.sponsor_settings for select to authenticated
  using ((select core.has_permission('sponsor.read', event_id)));
create policy sponsor_settings_manage on sponsor.sponsor_settings for all to authenticated
  using ((select core.has_permission('event.manage', event_id)))
  with check ((select core.has_permission('event.manage', event_id)));

alter table cms.sponsor_versions enable row level security;
alter table sponsor.sponsor_logo_versions enable row level security;
revoke all on cms.sponsor_versions, sponsor.sponsor_logo_versions from public, anon, authenticated;
grant select, insert, update, delete on cms.sponsor_versions to authenticated;
grant select, delete on sponsor.sponsor_logo_versions to authenticated;
grant insert (id, event_id, sponsorship_id, original_path, original_mime, original_bytes, alt_text)
  on sponsor.sponsor_logo_versions to authenticated;
grant update (alt_text, status) on sponsor.sponsor_logo_versions to authenticated;

create policy version_read on cms.sponsor_versions for select to authenticated
  using ((select core.has_permission('sponsor.read', event_id)) or (select core.has_permission('cms.read', event_id)));
create policy version_write on cms.sponsor_versions for all to authenticated
  using ((select core.has_permission('sponsor.write', event_id)) or (select core.has_permission('cms.write', event_id)))
  with check ((select core.has_permission('sponsor.write', event_id)) or (select core.has_permission('cms.write', event_id)));

create policy sponsor_logos_read on sponsor.sponsor_logo_versions for select to authenticated
  using ((select core.has_permission('sponsor.read', event_id)) or (select core.has_permission('cms.read', event_id)));
create policy sponsor_logos_write on sponsor.sponsor_logo_versions for all to authenticated
  using ((select core.has_permission('sponsor.write', event_id)) or (select core.has_permission('cms.write', event_id)))
  with check ((select core.has_permission('sponsor.write', event_id)) or (select core.has_permission('cms.write', event_id)));

create trigger sponsor_companies_set_updated_at before update on sponsor.sponsor_companies
  for each row execute function core.set_updated_at();
create trigger sponsor_contacts_set_updated_at before update on sponsor.sponsor_contacts
  for each row execute function core.set_updated_at();
create trigger sponsor_deals_set_updated_at before update on sponsor.sponsor_deals
  for each row execute function core.set_updated_at();
create trigger sponsor_versions_set_updated_at before update on cms.sponsor_versions
  for each row execute function core.set_updated_at();
create trigger a_sponsor_versions_guard_publish before insert or update or delete on cms.sponsor_versions
  for each row execute function core.guard_publish('sponsor.publish');
create trigger a_sponsor_logos_guard_publish before insert or update or delete on sponsor.sponsor_logo_versions
  for each row execute function core.guard_publish('sponsor.publish');

-- Tidsstämplad katalog per event, med fem nivåer och leveranser utan prisantaganden.
create function sponsor.seed_event_catalog(p_event uuid)
returns void
language plpgsql
set search_path = ''
as $$
begin
  insert into sponsor.tiers (event_id, slug, name, rank)
  values (p_event, 'main', 'Huvudpartner', 10), (p_event, 'platinum', 'Platina', 20),
    (p_event, 'gold', 'Guld', 30), (p_event, 'silver', 'Silver', 40), (p_event, 'bronze', 'Brons', 50)
  on conflict (event_id, slug) do nothing;

  insert into sponsor.packages (event_id, code, name, tier_id, rank)
  select event_id, slug, name, id, rank from sponsor.tiers
  where event_id = p_event and slug in ('main', 'platinum', 'gold', 'silver', 'bronze')
  on conflict (event_id, code) do nothing;

  insert into sponsor.package_benefits (event_id, package_id, benefit_key)
  select event_id, id, 'website_listing' from sponsor.packages
  where event_id = p_event and is_public_listing and code in ('main', 'platinum', 'gold', 'silver', 'bronze')
  on conflict (package_id, benefit_key) do nothing;

  insert into sponsor.deliverable_templates (event_id, package_id, type_key, days_before_event, required_for_publish)
  select p.event_id, p.id, t.key, t.days, t.required
  from sponsor.packages p
  cross join (values ('logo_web', 45, false), ('publication_consent', 30, true), ('website_listing', 0, false))
    t(key, days, required)
  where p.event_id = p_event and p.is_public_listing and p.code in ('main', 'platinum', 'gold', 'silver', 'bronze')
  on conflict (package_id, type_key) do nothing;
end;
$$;

select sponsor.seed_event_catalog(id) from core.events;

-- Lås dealen före läsning av befintligt sponsorskap så att anrop från trigger
-- och omförsök får samma resultat även vid samtidiga anrop.
create function sponsor.on_deal_won(deal_id uuid)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  deal sponsor.sponsor_deals%rowtype;
  company sponsor.sponsor_companies%rowtype;
  sponsorship uuid;
  start_date date;
  listing boolean;
begin
  select * into deal from sponsor.sponsor_deals d
  where d.id = $1 and core.has_permission('sponsor.write', d.event_id) for update;
  if not found then
    raise exception 'Saknar behörighet till affären' using errcode = '42501';
  end if;
  if deal.stage <> 'avtal_klart' then
    return null;
  end if;

  select s.id into sponsorship from sponsor.sponsorships s where s.deal_id = deal.id;
  if found then
    update sponsor.sponsor_deals set needs_attention = null
    where id = deal.id and needs_attention = 'deal_reverted';
    return sponsorship;
  end if;

  select * into strict company from sponsor.sponsor_companies c where c.id = deal.company_id;
  select (e.starts_at at time zone 'Europe/Stockholm')::date into strict start_date
  from core.events e where e.id = deal.event_id;

  select p.is_public_listing into listing from sponsor.packages p where p.id = deal.package_id;

  insert into sponsor.sponsorships (deal_id, event_id, slug)
  values (deal.id, deal.event_id, company.slug)
  returning id into sponsorship;

  insert into cms.sponsor_versions (event_id, sponsorship_id, version_no, display_name, website, package_id)
  values (deal.event_id, sponsorship, 1, company.name, company.website, deal.package_id);

  insert into sponsor.deal_deliverables (event_id, deal_id, type_key, due_on, required_for_publish)
  select deal.event_id, deal.id, d.key, start_date - coalesce(t.days_before_event, d.default_due_days_before_event),
    coalesce(t.required_for_publish, false)
  from sponsor.deliverable_types d
  left join sponsor.deliverable_templates t on t.type_key = d.key and t.package_id = deal.package_id
  where t.id is not null or exists (
    select 1 from sponsor.benefit_catalog b
    where b.deliverable_type_key = d.key and (
      exists (select 1 from sponsor.package_benefits pb where pb.package_id = deal.package_id and pb.benefit_key = b.key)
      or exists (select 1 from sponsor.deal_items i where i.deal_id = deal.id and i.benefit_key = b.key)
    )
  )
  on conflict on constraint deal_deliverables_deal_id_type_key_key do nothing;

  insert into sponsor.agreements (event_id, deal_id, offer_id)
  values (deal.event_id, deal.id, (select o.id from sponsor.offers o
    where o.deal_id = deal.id and o.status = 'accepted' order by o.version desc limit 1))
  on conflict on constraint agreements_deal_id_key do nothing;

  if deal.cash_ore > 0 then
    insert into sponsor.invoices (event_id, deal_id)
    values (deal.event_id, deal.id) on conflict on constraint invoices_deal_id_seq_key do nothing;
  end if;

  insert into sponsor.sponsor_tasks (event_id, deal_id, kind, title, owner_id, due_at, rule_key)
  select deal.event_id, deal.id, t.kind, t.title, deal.owner_id, now() + t.delay, t.rule_key
  from (values
    ('followup', 'Skicka välkomstmejl och leveranslista', interval '1 day', 'won.welcome', true),
    ('chase_assets', 'Samla in material för hemsidan', interval '1 day', 'won.assets', coalesce(listing, false)),
    ('invoice', 'Förbered fakturaunderlag', interval '1 day', 'won.invoice', deal.cash_ore > 0),
    ('followup', 'Be om två tips på nya sponsorer', interval '14 days', 'won.referrals', true)
  ) t(kind, title, delay, rule_key, enabled) where t.enabled
  on conflict on constraint sponsor_tasks_deal_id_rule_key_key do nothing;

  update sponsor.sponsor_deals set fulfilment_status = 'onboarding'
  where id = deal.id and fulfilment_status = 'not_started';
  return sponsorship;
end;
$$;

create function sponsor.validate_deal_stage()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if tg_op = 'UPDATE' then
    if new.stage = old.stage then
      return new;
    end if;
    if new.stage < old.stage and old.stage < 'avtal_klart' then
      return new;
    end if;
  end if;

  if new.stage between 'contacted' and 'avtal_klart' and new.owner_id is null then
    raise exception 'Välj en ansvarig innan affären flyttas framåt' using errcode = '23514';
  end if;
  if new.stage = 'contacted' and not exists (
    select 1 from sponsor.sponsor_activities a where a.deal_id = new.id
      and a.kind in ('call','email_out','email_in','meeting','sms')
  ) then
    raise exception 'Logga en kontaktaktivitet först' using errcode = '23514';
  end if;
  if new.stage = 'dialogue' and (nullif(btrim(new.qualification), '') is null or not exists (
    select 1 from sponsor.sponsor_contacts c where c.id = new.contact_id and c.email is not null
      and btrim(c.email) <> '' and c.anonymized_at is null
  )) then
    raise exception 'Fyll i kvalificering och kontaktpersonens e-post' using errcode = '23514';
  end if;
  if new.stage in ('offer_sent', 'negotiation') and not exists (
    select 1 from sponsor.offers o where o.deal_id = new.id and o.status in ('sent','viewed')
  ) then
    raise exception 'Affären behöver en skickad och öppen offert' using errcode = '23514';
  end if;
  if new.stage = 'avtal_klart' and new.manual_evidence_path is null and not exists (
    select 1 from sponsor.offers o where o.deal_id = new.id and o.status = 'accepted'
  ) and not exists (
    select 1 from sponsor.agreements a where a.deal_id = new.id and a.status = 'signed'
  ) then
    raise exception 'Registrera godkänd offert, signerat avtal eller manuellt bevis' using errcode = '23514';
  end if;
  return new;
end;
$$;

create function sponsor.record_deal_stage()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_op = 'UPDATE' and new.stage = old.stage then
    return null;
  end if;

  insert into sponsor.deal_stage_history (event_id, deal_id, previous_stage, stage, changed_by)
  values (new.event_id, new.id, case when tg_op = 'UPDATE' then old.stage end, new.stage, auth.uid());

  if tg_op = 'UPDATE' then
    insert into sponsor.sponsor_activities (event_id, deal_id, kind, summary)
    select new.event_id, new.id, 'stage_change', 'Stadium ändrat till ' || label
    from sponsor.stage_config where stage = new.stage and is_renewal = new.is_renewal;

    if old.stage = 'avtal_klart' and new.stage <> 'avtal_klart' then
      update sponsor.sponsor_deals set needs_attention = 'deal_reverted'
      where id = new.id;
      insert into sponsor.sponsor_tasks (event_id, deal_id, kind, title, owner_id, due_at, rule_key)
      values (new.event_id, new.id, 'followup', 'Granska publicering efter hävt sponsoravtal',
        new.owner_id, now(), 'won.review_reverted')
      on conflict (deal_id, rule_key) do update set done_at = null, snoozed_until = null, due_at = excluded.due_at;
    end if;
  end if;
  return null;
end;
$$;

-- Onboarding kontrollerar anroparens skrivbehörighet. Flaggan vid hävt
-- avtal påverkar inte den godkända webbversionen.
create function sponsor.start_deal_onboarding()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.stage = 'avtal_klart' and (tg_op = 'INSERT' or old.stage <> new.stage) then
    perform sponsor.on_deal_won(new.id);
  end if;
  return null;
end;
$$;

create function sponsor.touch_deal_activity()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  update sponsor.sponsor_deals set last_activity_at = greatest(last_activity_at, new.occurred_at)
  where id = new.deal_id and event_id = new.event_id and coalesce(last_activity_at < new.occurred_at, true);
  return null;
end;
$$;

create trigger sponsor_validate_deal_stage before insert or update of stage on sponsor.sponsor_deals
  for each row execute function sponsor.validate_deal_stage();
create trigger sponsor_record_deal_stage after insert or update of stage on sponsor.sponsor_deals
  for each row execute function sponsor.record_deal_stage();
create trigger sponsor_start_deal_onboarding after insert or update of stage on sponsor.sponsor_deals
  for each row execute function sponsor.start_deal_onboarding();
create trigger sponsor_touch_deal_activity after insert on sponsor.sponsor_activities
  for each row execute function sponsor.touch_deal_activity();

create function sponsor.accept_offer_manual(p_offer uuid, p_evidence_path text)
returns uuid
language plpgsql
set search_path = ''
as $$
declare
  deal uuid;
begin
  select o.deal_id into deal from sponsor.offers o where o.id = p_offer;
  perform 1 from sponsor.sponsor_deals d where d.id = deal for update;
  update sponsor.offers set status = 'accepted', accepted_at = now(), accepted_by = auth.uid(),
    evidence_path = p_evidence_path
  where id = p_offer and status in ('sent','viewed');

  if not found and not exists (select 1 from sponsor.offers o where o.id = p_offer and o.status = 'accepted') then
    raise exception 'Offerten kan inte godkännas' using errcode = '42501';
  end if;

  update sponsor.sponsor_deals set stage = 'avtal_klart' where id = deal and stage <> 'avtal_klart';
  return sponsor.on_deal_won(deal);
end;
$$;

create function sponsor.anonymize_contact(p_contact uuid)
returns void
language sql
set search_path = ''
as $$
  update sponsor.sponsor_contacts
    set name = 'Anonymiserad kontakt', email = null, phone = null,
        do_not_contact = true, retention_until = null, anonymized_at = now()
  where id = p_contact and anonymized_at is null;
$$;

-- Godkänd logotyp är en oföränderlig version. Byte görs med en ny fil och
-- en ny innehållsversion. Publiceringsbehörighet krävs även för arkivering.
create function sponsor.protect_logo_version()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  stored boolean;
begin
  if old.status in ('published', 'archived') and
     (to_jsonb(old) - 'status') is distinct from (to_jsonb(new) - 'status') then
    raise exception 'Skapa en ny logotypversion för att ändra en godkänd logotyp' using errcode = '23514';
  end if;
  if old.status in ('published', 'archived') and new.status = 'draft' then
    raise exception 'En godkänd logotyp kan inte återgå till utkast' using errcode = '23514';
  end if;
  if new.status = 'published' and old.status <> 'published' and to_regclass('storage.objects') is not null then
    execute 'select exists (select 1 from storage.objects where bucket_id = $1 and name = $2)'
      into stored using 'sponsor-public', new.public_path;
    if not stored then
      raise exception 'Den bearbetade logotypfilen saknas i Storage' using errcode = '23514';
    end if;
  end if;
  return new;
end;
$$;

create trigger b_protect_logo_version before update on sponsor.sponsor_logo_versions
  for each row execute function sponsor.protect_logo_version();

-- Guard_publish kontrollerar anroparens rättigheter först. Regelkontrollen
-- läser CRM-data under ägarens rätt för att inte ge CMS-redaktörer CRM-läsrätt.
create function sponsor.validate_content_version()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  parent sponsor.sponsorships%rowtype;
  package sponsor.packages%rowtype;
  tier sponsor.tiers%rowtype;
  blockers text;
  actor uuid := auth.uid();
begin
  if tg_op = 'INSERT' then
    if new.review_state <> 'draft' then
      raise exception 'En sponsorversion måste börja som utkast' using errcode = '23514';
    end if;
    new.created_by := actor;
    new.submitted_by := null;
    new.submitted_at := null;
    new.reviewed_by := null;
    new.reviewed_at := null;
    new.tier_slug := null;
    new.tier_name := null;
    new.tier_rank := null;
    return new;
  end if;

  if (new.id, new.event_id, new.sponsorship_id, new.version_no, new.created_by, new.created_at)
    is distinct from (old.id, old.event_id, old.sponsorship_id, old.version_no, old.created_by, old.created_at) then
    raise exception 'Versionsidentiteten kan inte ändras' using errcode = '23514';
  end if;

  new.submitted_by := old.submitted_by;
  new.submitted_at := old.submitted_at;
  new.reviewed_by := old.reviewed_by;
  new.reviewed_at := old.reviewed_at;
  new.tier_slug := old.tier_slug;
  new.tier_name := old.tier_name;
  new.tier_rank := old.tier_rank;

  if old.review_state in ('in_review','approved','rejected','withdrawn')
    and (new.display_name, new.tagline, new.description, new.website, new.logo_version_id,
      new.dark_logo_version_id, new.package_id) is distinct from
    (old.display_name, old.tagline, old.description, old.website, old.logo_version_id,
      old.dark_logo_version_id, old.package_id) then
    raise exception 'Innehåll som har skickats för granskning är låst' using errcode = '23514';
  end if;

  if new.review_state = old.review_state then
    if old.review_state = 'approved' and new.go_live_at is distinct from old.go_live_at then
      raise exception 'Skapa en ny version för att ändra publiceringstiden' using errcode = '23514';
    end if;
    return new;
  end if;

  if old.review_state = 'draft' and new.review_state = 'in_review' then
    new.submitted_by := actor;
    new.submitted_at := now();
    return new;
  end if;

  if old.review_state = 'in_review' and new.review_state = 'rejected' then
    if not core.has_permission('sponsor.publish', new.event_id) then
      raise exception 'Saknar rätt att granska sponsorversionen' using errcode = '42501';
    end if;
    if nullif(btrim(new.review_comment), '') is null then
      raise exception 'Ange en granskningskommentar' using errcode = '23514';
    end if;
    new.reviewed_by := actor;
    new.reviewed_at := now();
    return new;
  end if;

  if old.review_state = 'approved' and new.review_state = 'withdrawn' then
    return new;
  end if;

  if old.review_state <> 'in_review' or new.review_state <> 'approved' then
    raise exception 'Otillåten övergång i sponsorgranskningen' using errcode = '23514';
  end if;

  if not core.has_permission('sponsor.publish', new.event_id) then
    raise exception 'Saknar rätt att godkänna sponsorversionen' using errcode = '42501';
  end if;

  if exists (select 1 from sponsor.sponsor_settings
      where event_id = new.event_id and require_four_eyes)
    and (actor is null or actor is not distinct from old.created_by or actor is not distinct from old.submitted_by) then
    raise exception 'En annan granskare måste godkänna versionen' using errcode = '42501';
  end if;

  select * into strict parent from sponsor.sponsorships where id = new.sponsorship_id for update;
  select * into package from sponsor.packages where id = new.package_id for update;
  select * into tier from sponsor.tiers where id = package.tier_id and event_id = new.event_id;
  select string_agg(r.message, '; ' order by r.code) into blockers
    from sponsor.sponsorship_readiness(new.id) r;
  if blockers is not null then
    raise exception '%', blockers using errcode = '23514';
  end if;

  if package.max_count is not null and (
    select count(distinct v.sponsorship_id) from cms.sponsor_versions v
    join sponsor.sponsorships s on s.id = v.sponsorship_id
    where v.package_id = package.id and v.status = 'published' and v.sponsorship_id <> parent.id
      and s.status = 'published' and s.hidden_at is null and (s.unpublish_at is null or s.unpublish_at > now())
  ) >= package.max_count then
    raise exception 'Paketet har inga lediga publiceringsplatser' using errcode = '23514';
  end if;

  new.tier_slug := tier.slug;
  new.tier_name := tier.name;
  new.tier_rank := tier.rank;
  new.reviewed_by := actor;
  new.reviewed_at := now();
  return new;
end;
$$;

create trigger b_validate_content_version before insert or update on cms.sponsor_versions
  for each row execute function sponsor.validate_content_version();

create function sponsor.approve_version(p_version uuid, p_go_live timestamptz)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  event uuid;
  sponsorship uuid;
begin
  select v.event_id into event from cms.sponsor_versions v
  where v.id = p_version and core.has_permission('sponsor.publish', v.event_id);
  if not found then
    raise exception 'Saknar rätt att godkänna sponsorversionen' using errcode = '42501';
  end if;

  update cms.sponsor_versions set status = 'published', review_state = 'approved', go_live_at = p_go_live
  where id = p_version and event_id = event and review_state = 'in_review'
  returning sponsorship_id into sponsorship;
  if not found then
    raise exception 'Versionen väntar inte på granskning' using errcode = '23514';
  end if;

  update sponsor.sponsorships set status = 'published'
  where id = sponsorship and status <> 'published';
end;
$$;

create function sponsor.sponsorship_readiness(p_version uuid)
returns table (code text, message text)
language sql
stable
security definer
set search_path = ''
as $$
  select b.code, b.message
  from cms.sponsor_versions v
  join sponsor.sponsorships s on s.id = v.sponsorship_id
  left join sponsor.sponsor_deals d on d.id = s.deal_id
  left join sponsor.packages p on p.id = v.package_id
  left join sponsor.tiers t on t.id = p.tier_id
  left join sponsor.sponsor_logo_versions l on l.id = v.logo_version_id
  left join sponsor.sponsor_logo_versions dark on dark.id = v.dark_logo_version_id
  cross join lateral (values
    ('deal_not_won', 'Affären måste vara vunnen och paketet aktuellt',
      not coalesce(d.stage = 'avtal_klart' and d.package_id = p.id, false)),
    ('package_not_public', 'Paketet och nivån måste vara publika',
      not coalesce(p.is_public_listing and t.is_public, false)),
    ('logo_missing', 'Godkänd logotyp krävs', l.status is distinct from 'published'::core.publish_status),
    ('dark_logo_missing', 'Godkänd mörk logotyp krävs',
      v.dark_logo_version_id is not null and dark.status is distinct from 'published'::core.publish_status),
    ('delivery_pending', 'Obligatorisk leverans saknas eller väntar på godkännande',
      exists (select 1 from sponsor.deal_deliverables x
        where x.deal_id = d.id and x.required_for_publish and x.status not in ('approved','published'))
      or exists (select 1 from sponsor.deliverable_templates x
        where x.package_id = p.id and x.required_for_publish and not exists (
          select 1 from sponsor.deal_deliverables required
          where required.deal_id = d.id and required.type_key = x.type_key and required.status in ('approved','published')
        )))
  ) b(code, message, blocked)
  where v.id = p_version and b.blocked
    and (core.has_permission('sponsor.read', v.event_id) or core.has_permission('cms.read', v.event_id)
      or core.has_permission('sponsor.publish', v.event_id));
$$;

create function sponsor.rollback_to_version(p_sponsorship uuid, p_version_no integer)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  event uuid;
  draft uuid;
begin
  select s.event_id into event from sponsor.sponsorships s
  where s.id = p_sponsorship and (core.has_permission('sponsor.write', s.event_id)
    or core.has_permission('cms.write', s.event_id)) for update;
  if not found then
    raise exception 'Saknar rätt att skapa sponsorutkast' using errcode = '42501';
  end if;

  insert into cms.sponsor_versions (event_id, sponsorship_id, version_no, display_name, tagline,
    description, website, logo_version_id, dark_logo_version_id, package_id)
  select event, p_sponsorship,
    (select max(n.version_no) + 1 from cms.sponsor_versions n where n.sponsorship_id = p_sponsorship),
    v.display_name, v.tagline, v.description, v.website, v.logo_version_id, v.dark_logo_version_id,
    d.package_id
  from cms.sponsor_versions v
  join sponsor.sponsorships s on s.id = v.sponsorship_id
  join sponsor.sponsor_deals d on d.id = s.deal_id
  where v.sponsorship_id = p_sponsorship and v.version_no = p_version_no
    and v.review_state in ('approved','rejected','withdrawn')
  returning id into draft;

  if not found then
    raise exception 'Versionen kan inte användas som utkast' using errcode = '23514';
  end if;
  return draft;
end;
$$;

create function sponsor.hide_sponsorship(p_sponsorship uuid, p_reason text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  update sponsor.sponsorships s set hidden_at = now(), hidden_reason = p_reason
  where s.id = p_sponsorship and core.has_permission('sponsor.publish', s.event_id);
  if not found then
    raise exception 'Saknar rätt att dölja sponsorskapet' using errcode = '42501';
  end if;
end;
$$;

create function sponsor.unhide_sponsorship(p_sponsorship uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  update sponsor.sponsorships s set hidden_at = null, hidden_reason = null
  where s.id = p_sponsorship and core.has_permission('sponsor.publish', s.event_id);
  if not found then
    raise exception 'Saknar rätt att visa sponsorskapet' using errcode = '42501';
  end if;
end;
$$;

create table sponsor.package_placements (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null,
  package_id uuid not null,
  surface text not null check (surface in ('home_hero','home_partners','sponsor_list','sponsor_page','footer','news_footer')),
  logo_size text not null check (logo_size in ('xl','l','m','s','xs')),
  show_name boolean not null default true,
  show_description boolean not null default false,
  show_link boolean not null default true,
  max_items integer check (max_items > 0),
  sort_weight integer not null default 100,
  unique (package_id, surface),
  foreign key (event_id, package_id) references sponsor.packages(event_id, id)
);

alter table sponsor.package_placements enable row level security;
revoke all on sponsor.package_placements from public, anon, authenticated;
grant select, insert, update, delete on sponsor.package_placements to authenticated;
create policy package_placements_read on sponsor.package_placements for select to authenticated
  using ((select core.has_permission('sponsor.read', event_id)));
create policy package_placements_write on sponsor.package_placements for all to authenticated
  using ((select core.has_permission('event.manage', event_id)))
  with check ((select core.has_permission('event.manage', event_id)));

create function sponsor.seed_web_placements(p_event uuid)
returns void
language sql
set search_path = ''
as $$
  insert into sponsor.package_placements (event_id, package_id, surface, logo_size)
  select p.event_id, p.id, defaults.surface, defaults.logo_size
  from sponsor.packages p
  join (values
    ('main','home_hero','xl'), ('main','home_partners','l'), ('main','sponsor_list','xl'),
    ('platinum','home_partners','l'), ('platinum','sponsor_list','l'),
    ('gold','sponsor_list','m'), ('silver','sponsor_list','s'), ('bronze','sponsor_list','xs')
  ) defaults(code, surface, logo_size) on defaults.code = p.code
  where p.event_id = p_event and p.is_public_listing
  on conflict (package_id, surface) do nothing;
$$;

select sponsor.seed_web_placements(id) from core.events;
create function sponsor.seed_new_event_catalog()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform sponsor.seed_event_catalog(new.id);
  perform sponsor.seed_web_placements(new.id);
  return null;
end;
$$;

create trigger seed_sponsor_catalog after insert on core.events
  for each row execute function sponsor.seed_new_event_catalog();

-- Operativa läsmodeller använder anroparens RLS, inklusive bakom joins.
create view sponsor.v_sponsor_forecast with (security_invoker = true) as
select d.event_id, d.owner_id, d.stage, count(*) as deal_count, sum(d.cash_ore) as cash_ore,
  sum(d.in_kind_ore) as in_kind_ore, sum(d.cash_ore::numeric * c.probability / 100) as weighted_cash_ore,
  sum(d.in_kind_ore::numeric * c.probability / 100) as weighted_in_kind_ore
from sponsor.sponsor_deals d join sponsor.stage_config c using (stage, is_renewal)
where d.stage not in ('lost','on_hold')
group by d.event_id, d.owner_id, d.stage;

create view sponsor.v_sponsor_funnel with (security_invoker = true) as
select event_id, previous_stage, stage, count(*) as transition_count
from sponsor.deal_stage_history
group by event_id, previous_stage, stage;

create view sponsor.v_sponsor_lagging with (security_invoker = true) as
select d.event_id, d.id as deal_id, d.owner_id, coalesce(d.last_activity_at, d.created_at) as last_touched,
  d.next_step_due
from sponsor.sponsor_deals d join sponsor.stage_config c using (stage, is_renewal)
where c.stale_after_days is not null and (
  d.next_step_due < now() or coalesce(d.last_activity_at, d.created_at) < now() - make_interval(days => c.stale_after_days)
  or exists (select 1 from sponsor.sponsor_tasks t where t.deal_id = d.id and t.done_at is null
    and greatest(t.due_at, t.snoozed_until) < now())
);

create view sponsor.v_sponsor_money with (security_invoker = true) as
select i.id as invoice_id, i.event_id, i.deal_id, i.status, i.due_on,
  coalesce(l.ex_vat_ore, 0) as ex_vat_ore, coalesce(l.vat_ore, 0) as vat_ore, coalesce(p.paid_ore, 0) as paid_ore
from sponsor.invoices i
left join lateral (select sum(round(quantity * unit_price_ore)) as ex_vat_ore,
  sum(round(quantity * unit_price_ore * vat_rate)) as vat_ore
  from sponsor.invoice_lines where invoice_id = i.id) l on true
left join lateral (select sum(amount_ore) as paid_ore from sponsor.payments where invoice_id = i.id) p on true;

revoke all on sponsor.v_sponsor_forecast, sponsor.v_sponsor_funnel, sponsor.v_sponsor_lagging,
  sponsor.v_sponsor_money from public, anon, authenticated;
grant select on sponsor.v_sponsor_forecast, sponsor.v_sponsor_funnel, sponsor.v_sponsor_lagging,
  sponsor.v_sponsor_money to authenticated;

-- De publika uppgifterna kommer från en godkänd snapshot. Företagsnamn,
-- paket, nivå och logotyp byts därför först när en ny version går live.
create view cms.current_sponsor_versions as
select s.id as sponsorship_id, s.event_id, s.slug, s.sort_order, v.display_name, v.tagline, v.description,
  v.website, v.package_id, v.tier_slug, v.tier_name, v.tier_rank, v.logo_version_id,
  v.dark_logo_version_id
from sponsor.sponsorships s
join core.events e on e.id = s.event_id and e.stage not in ('draft','finished')
join lateral (
  select v.* from cms.sponsor_versions v
  where v.sponsorship_id = s.id and v.event_id = s.event_id
    and v.status = 'published' and v.review_state = 'approved' and v.go_live_at <= now()
  order by v.version_no desc
  limit 1
) v on true
join sponsor.sponsor_logo_versions l on l.event_id = s.event_id and l.sponsorship_id = s.id
  and l.id = v.logo_version_id and l.status = 'published'
where s.status = 'published' and s.deal_id is not null and s.hidden_at is null
  and (s.unpublish_at is null or s.unpublish_at > now());

revoke all on cms.current_sponsor_versions from public, anon, authenticated;

create or replace view pub.sponsors as
select v.sponsorship_id as id, v.event_id, v.display_name as name, v.slug, v.website, v.description,
  v.logo_version_id as logo_id, v.tier_slug, v.tier_name, v.tier_rank, v.sort_order
from cms.current_sponsor_versions v;

create view pub.sponsor_logos as
select v.sponsorship_id, v.event_id, logo.id, logo.public_path, logo.public_mime, logo.width,
  logo.height, logo.alt_text, coalesce(logo.id = v.dark_logo_version_id, false) as is_dark
from cms.current_sponsor_versions v
join sponsor.sponsor_logo_versions logo on logo.event_id = v.event_id and logo.sponsorship_id = v.sponsorship_id
  and logo.id in (v.logo_version_id, v.dark_logo_version_id) and logo.status = 'published';

create view pub.sponsor_placements as
select sponsorship_id, event_id, slug, surface, logo_size, show_name, show_description, show_link,
  row_number() over (partition by event_id, surface order by tier_rank, sort_weight, sort_order, display_name, sponsorship_id) as sort
from (
  select v.*, p.surface, p.logo_size, p.show_name, p.show_description, p.show_link, p.sort_weight, p.max_items,
    row_number() over (partition by p.package_id, p.surface order by v.sort_order, v.display_name, v.sponsorship_id) as package_sort
  from cms.current_sponsor_versions v
  join sponsor.package_placements p on p.event_id = v.event_id and p.package_id = v.package_id
) placements
where max_items is null or package_sort <= max_items;

revoke all on pub.sponsors, pub.sponsor_logos, pub.sponsor_placements from public, anon, authenticated;
grant select on pub.sponsors, pub.sponsor_logos, pub.sponsor_placements to anon, authenticated;

-- Undvik att kontaktuppgifter och fritext kopieras permanent vid gallring.
select audit.attach('sponsor.sponsor_companies', array['org_number','internal_note']);
select audit.attach('sponsor.sponsor_contacts', array['name','email','phone']);
select audit.attach('sponsor.lead_tips', array['suggestion','company_name']);
select audit.attach('sponsor.suppressions', array['email','reason']);
select audit.attach('sponsor.sponsor_activities', array['summary']);
select audit.attach('sponsor.offers', array['snapshot','evidence_path']);
select audit.attach('sponsor.agreements', array['notes','signed_file_path']);
select audit.attach('sponsor.deal_deliverables', array['text_value','asset_path','reject_reason']);
select audit.attach('sponsor.sponsor_deals', array['qualification','next_step','manual_evidence_path']);
select audit.attach('sponsor.sponsor_tasks', array['title']);
select audit.attach('sponsor.packages');
select audit.attach('sponsor.package_benefits', array['notes']);
select audit.attach('sponsor.placements');
select audit.attach('sponsor.placement_slots');
select audit.attach('sponsor.deal_items', array['notes','label']);
select audit.attach('sponsor.deal_stage_history');
select audit.attach('sponsor.invoices', array['payment_reference']);
select audit.attach('sponsor.invoice_lines', array['label']);
select audit.attach('sponsor.payments', array['external_reference']);
select audit.attach('sponsor.import_batches', array['filename','stats']);
select audit.attach('sponsor.package_placements');
select audit.attach('sponsor.sponsor_settings');
select audit.attach('sponsor.sponsor_logo_versions', array['original_path']);
select audit.attach('cms.sponsor_versions', '{}', true);

-- Endast privata raster-/vektororiginal är klientskrivbara, i eventets
-- sponsorsökväg. Tjänsterollen hanterar publicerbara rasterkopior.
create function sponsor.can_access_logo_original(p_path text, p_write boolean)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from sponsor.sponsorships s
    where s.id = case when split_part(p_path, '/', 4) ~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
        then split_part(p_path, '/', 4)::uuid end
      and p_path ~ ('^events/' || s.event_id || '/sponsors/' || s.id || '/[a-zA-Z0-9._-]+$')
      and split_part(p_path, '/', 5) not in ('.','..')
      and (case when p_write then
        core.has_permission('sponsor.write', s.event_id) or core.has_permission('cms.write', s.event_id)
      else
        core.has_permission('sponsor.read', s.event_id) or core.has_permission('cms.read', s.event_id)
      end)
  );
$$;

do $$
begin
  if to_regclass('storage.buckets') is null or to_regclass('storage.objects') is null then
    return;
  end if;

  insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types) values
    ('sponsor-originals', 'sponsor-originals', false, 10485760,
      array['image/svg+xml','image/png','image/jpeg','image/webp']),
    ('sponsor-public', 'sponsor-public', true, 1048576,
      array['image/png','image/webp'])
  on conflict (id) do update
  set public = excluded.public, file_size_limit = excluded.file_size_limit,
    allowed_mime_types = excluded.allowed_mime_types;

  create policy sponsor_original_read on storage.objects for select to authenticated
    using (bucket_id = 'sponsor-originals' and sponsor.can_access_logo_original(name, false));
  create policy sponsor_original_insert on storage.objects for insert to authenticated
    with check (bucket_id = 'sponsor-originals' and sponsor.can_access_logo_original(name, true));
end;
$$;

revoke all on function sponsor.seed_event_catalog(uuid), sponsor.seed_new_event_catalog(),
  sponsor.seed_web_placements(uuid), sponsor.validate_deal_stage(), sponsor.record_deal_stage(),
  sponsor.start_deal_onboarding(), sponsor.touch_deal_activity(), sponsor.protect_logo_version(),
  sponsor.validate_content_version(), sponsor.on_deal_won(uuid), sponsor.accept_offer_manual(uuid,text),
  sponsor.anonymize_contact(uuid), sponsor.approve_version(uuid,timestamptz), sponsor.sponsorship_readiness(uuid),
  sponsor.rollback_to_version(uuid,integer), sponsor.hide_sponsorship(uuid,text), sponsor.unhide_sponsorship(uuid),
  sponsor.can_access_logo_original(text,boolean) from public, anon, authenticated;
grant execute on function sponsor.on_deal_won(uuid), sponsor.accept_offer_manual(uuid,text),
  sponsor.anonymize_contact(uuid), sponsor.approve_version(uuid,timestamptz), sponsor.sponsorship_readiness(uuid),
  sponsor.rollback_to_version(uuid,integer), sponsor.hide_sponsorship(uuid,text), sponsor.unhide_sponsorship(uuid),
  sponsor.can_access_logo_original(text,boolean) to authenticated;
grant select on sponsor.sponsor_logo_versions to service_role;
grant update (public_path, public_mime, public_bytes, width, height, original_sha256)
  on sponsor.sponsor_logo_versions to service_role;
