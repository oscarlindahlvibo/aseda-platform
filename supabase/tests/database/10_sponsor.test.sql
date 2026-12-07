begin;
create extension if not exists pgtap with schema extensions;
set local search_path = extensions, public;

select plan(75);

insert into auth.users (id, email, raw_app_meta_data, raw_user_meta_data) values
  ('10000000-0000-0000-0000-000000000001', 'forsaljare@test.invalid', '{"kind":"admin"}', '{}'),
  ('10000000-0000-0000-0000-000000000002', 'sponsor@test.invalid', '{"kind":"admin"}', '{}'),
  ('10000000-0000-0000-0000-000000000003', 'redaktor@test.invalid', '{"kind":"admin"}', '{}'),
  ('10000000-0000-0000-0000-000000000004', 'baren@test.invalid', '{"kind":"staff"}', '{}'),
  ('10000000-0000-0000-0000-000000000005', 'eventadmin@test.invalid', '{"kind":"admin"}', '{}');

insert into core.events (id, slug, year, name, starts_at, ends_at, stage) values
  ('10000000-0000-0000-0000-000000000011', 'sponsor-2027', 2027, 'Testevent', '2027-08-20 08:00+02',
    '2027-08-22 18:00+02', 'announced'),
  ('10000000-0000-0000-0000-000000000012', 'sponsor-2028', 2028, 'Eventutkast', '2028-08-20 08:00+02',
    '2028-08-22 18:00+02', 'draft');

insert into core.role_assignments (profile_id, role_id, event_id)
select a.profile_id::uuid, r.id, a.event_id::uuid
from (values
  ('10000000-0000-0000-0000-000000000001', 'sponsor_sales', '10000000-0000-0000-0000-000000000011'),
  ('10000000-0000-0000-0000-000000000002', 'sponsor_manager', '10000000-0000-0000-0000-000000000011'),
  ('10000000-0000-0000-0000-000000000003', 'content_editor', '10000000-0000-0000-0000-000000000011'),
  ('10000000-0000-0000-0000-000000000004', 'bar_staff', '10000000-0000-0000-0000-000000000011'),
  ('10000000-0000-0000-0000-000000000005', 'event_admin', '10000000-0000-0000-0000-000000000011')
) a(profile_id, role_key, event_id)
join core.roles r on r.key = a.role_key;

insert into core.organizations (id, slug, name)
values ('10000000-0000-0000-0000-000000000030', 'aldre-sponsor', 'Ogranskad äldre sponsor');
insert into sponsor.sponsorships (event_id, organization_id, status)
values ('10000000-0000-0000-0000-000000000011', '10000000-0000-0000-0000-000000000030', 'published');

insert into sponsor.sponsor_companies (id, event_id, name, slug, website, internal_note) values
  ('10000000-0000-0000-0000-000000000021', '10000000-0000-0000-0000-000000000011', 'Testpartner',
    'testpartner', 'https://test.invalid', 'Intern anteckning'),
  ('10000000-0000-0000-0000-000000000022', '10000000-0000-0000-0000-000000000012', 'Nästa års prospekt',
    'prospekt', null, null);

insert into sponsor.sponsor_contacts (id, event_id, company_id, name, email, legal_basis)
values ('10000000-0000-0000-0000-000000000031', '10000000-0000-0000-0000-000000000011',
  '10000000-0000-0000-0000-000000000021', 'Intern kontakt', 'kontakt@test.invalid', 'legitimate_interest');

insert into sponsor.sponsor_deals (id, event_id, company_id, package_id, owner_id, cash_ore)
select '10000000-0000-0000-0000-000000000041', p.event_id, '10000000-0000-0000-0000-000000000021',
  p.id, '10000000-0000-0000-0000-000000000001', 250000
from sponsor.packages p
where p.code = 'gold' and p.event_id = '10000000-0000-0000-0000-000000000011';

insert into sponsor.sponsor_deals (id, event_id, company_id)
values ('10000000-0000-0000-0000-000000000042', '10000000-0000-0000-0000-000000000012',
  '10000000-0000-0000-0000-000000000022');

insert into sponsor.placements (id, event_id, name)
values ('10000000-0000-0000-0000-000000000050', '10000000-0000-0000-0000-000000000011', 'Scen');
insert into sponsor.placement_slots (id, event_id, placement_id, slot_no)
values ('10000000-0000-0000-0000-000000000051', '10000000-0000-0000-0000-000000000011',
  '10000000-0000-0000-0000-000000000050', 1);

create function pg_temp.set_sponsor_jwt(p_user uuid, p_aal text default 'aal2')
returns void language sql as $$
  select set_config('request.jwt.claims',
    jsonb_build_object('sub', p_user, 'role', 'authenticated', 'aal', p_aal)::text, true);
$$;

select is((select count(*)::int from sponsor.stage_config), 16, 'Alla stadier är seedade för nyförsäljning och förnyelse');
select is((select count(*)::int from sponsor.tiers), 10, 'Fem nivåer seedas per event');
select is((select count(*)::int from sponsor.packages where price_ore is not null), 0, 'Startpaketen saknar beslutade priser');
select is((select count(*)::int from pg_class c join pg_namespace n on n.oid = c.relnamespace
  where n.nspname in ('sponsor','cms') and c.relkind = 'r'
    and (not c.relrowsecurity or has_table_privilege('anon', c.oid, 'SELECT, INSERT, UPDATE, DELETE')
         or has_any_column_privilege('anon', c.oid, 'SELECT, INSERT, UPDATE, REFERENCES'))),
  0, 'Alla CRM- och CMS-tabeller har RLS och saknar anonyma grants');

set local role anon;
select throws_ok($$select * from sponsor.sponsor_companies$$, '42501', null, 'Anon nekas direktläsning av bolag');
select throws_ok($$select * from cms.sponsor_versions$$, '42501', null, 'Anon nekas direktläsning av versioner');
select throws_ok($$select sponsor.on_deal_won('10000000-0000-0000-0000-000000000041')$$,
  '42501', null, 'Anon får inte starta onboarding');
select is((select count(*)::int from pub.sponsors), 0, 'Äldre publicerad rad utan godkänd version är dold');
select is((select array_agg(column_name::text order by ordinal_position) from information_schema.columns
  where table_schema = 'pub' and table_name = 'sponsors'),
  array['id','event_id','name','slug','website','description','logo_id','tier_slug','tier_name','tier_rank','sort_order'],
  'Sponsorvyn exponerar exakt de avsedda publika kolumnerna');
select is((select array_agg(column_name::text order by ordinal_position) from information_schema.columns
  where table_schema = 'pub' and table_name = 'sponsor_logos'),
  array['sponsorship_id','event_id','id','public_path','public_mime','width','height','alt_text','is_dark'],
  'Logotypvyn exponerar bara metadata om den publika filen');

select pg_temp.set_sponsor_jwt('10000000-0000-0000-0000-000000000004');
set local role authenticated;
select is((select count(*)::int from sponsor.sponsor_companies), 0, 'Barpersonal har ingen CRM-läsrätt');
select is((select count(*)::int from sponsor.v_sponsor_forecast), 0, 'Prognosvyn respekterar RLS');
select throws_ok($$insert into sponsor.sponsor_companies (event_id, name, slug)
  values ('10000000-0000-0000-0000-000000000011','Obehörig','obehorig')$$,
  '42501', null, 'Barpersonal nekas att skapa bolag');
select throws_ok($$select sponsor.on_deal_won('10000000-0000-0000-0000-000000000041')$$,
  '42501', null, 'Barpersonal nekas att köra onboarding');

select pg_temp.set_sponsor_jwt('10000000-0000-0000-0000-000000000001','aal1');
select is((select count(*)::int from sponsor.sponsor_deals), 0, 'Säljarens MFA-krav gäller även i sponsorflödet');
select pg_temp.set_sponsor_jwt('10000000-0000-0000-0000-000000000001');
select is((select count(*)::int from sponsor.sponsor_companies), 1, 'Säljaren ser endast bolag i sitt event');
select throws_ok($$insert into sponsor.packages (event_id, code, name, is_public_listing)
  values ('10000000-0000-0000-0000-000000000011', 'annat', 'Annat', false)$$,
  '42501', null, 'Säljaren får inte ändra paketkatalogen');
select throws_ok($$select sponsor.on_deal_won('10000000-0000-0000-0000-000000000042')$$,
  '42501', null, 'Påvisat deal-id ger ingen behörighet i ett annat event');
select ok(sponsor.on_deal_won('10000000-0000-0000-0000-000000000041') is null, 'Lead utlöser ingen onboarding');
select throws_ok($$update sponsor.sponsor_deals set stage = 'lost' where id = '10000000-0000-0000-0000-000000000041'$$,
  '23514', null, 'Förlorad affär kräver orsak');
select throws_ok($$update sponsor.sponsor_deals set stage = 'on_hold' where id = '10000000-0000-0000-0000-000000000041'$$,
  '23514', null, 'Vilande affär kräver återupptagningsdatum');
select throws_ok($$update sponsor.sponsor_deals set stage = 'contacted', next_step = 'Ring upp', next_step_due = now()
  where id = '10000000-0000-0000-0000-000000000041'$$, '23514', null, 'Kontaktad kräver en kontaktaktivitet');
select throws_ok($$update sponsor.sponsor_deals set stage = 'avtal_klart'
  where id = '10000000-0000-0000-0000-000000000041'$$, '23514', null, 'Vinst kräver bevis, avtal eller offert');

insert into sponsor.sponsor_activities (event_id, deal_id, kind, summary, occurred_at)
values ('10000000-0000-0000-0000-000000000011', '10000000-0000-0000-0000-000000000041',
  'call', 'Ringde kontaktpersonen', now() - interval '1 day');
select ok((select last_activity_at is not null from sponsor.sponsor_deals), 'Kontaktloggen uppdaterar senaste aktivitet');
select throws_ok($$delete from sponsor.sponsor_activities$$, '42501', null, 'Kontaktloggen kan inte redigeras i efterhand');
select lives_ok($$update sponsor.sponsor_deals set stage = 'contacted', next_step = 'Ring upp', next_step_due = now()
  where id = '10000000-0000-0000-0000-000000000041'$$, 'Kontaktad fungerar med registrerad aktivitet och nästa steg');

insert into sponsor.deal_items (event_id, deal_id, placement_slot_id, label)
values ('10000000-0000-0000-0000-000000000011', '10000000-0000-0000-0000-000000000041',
  '10000000-0000-0000-0000-000000000051', 'Banderoll på scen');
select throws_ok($$insert into sponsor.deal_items (event_id, deal_id, placement_slot_id, label)
  values ('10000000-0000-0000-0000-000000000011', '10000000-0000-0000-0000-000000000041',
    '10000000-0000-0000-0000-000000000051', 'Extra banderoll')$$,
  '23505', null, 'En bokad plats kan inte dubbelbokas');

insert into sponsor.offers (id, event_id, deal_id, version, status, snapshot, total_ex_vat_ore, vat_ore, sent_at)
values ('10000000-0000-0000-0000-000000000061', '10000000-0000-0000-0000-000000000011',
  '10000000-0000-0000-0000-000000000041', 1, 'sent', '{}', 250000, 62500, now());
select lives_ok($$select sponsor.accept_offer_manual('10000000-0000-0000-0000-000000000061', 'avtal/bevis.pdf')$$,
  'Manuellt godkänd offert sätter avtal klart och startar onboarding via triggern');
select is((select stage::text from sponsor.sponsor_deals), 'avtal_klart', 'Offerten flyttar dealen till avtal klart');
select is(sponsor.on_deal_won('10000000-0000-0000-0000-000000000041'),
  (select id from sponsor.sponsorships where slug = 'testpartner'), 'Omförsök returnerar samma sponsorskap');
select is((select count(*)::int from cms.sponsor_versions), 1, 'Omförsök skapar inga extra utkast');
select is((select count(*)::int from sponsor.sponsor_tasks), 4, 'Onboarding skapar fyra uppgifter för ett betalt webbpaket');
select is((select count(*)::int from sponsor.agreements), 1, 'Onboarding skapar avtalsutkast');
select is((select count(*)::int from sponsor.invoices), 1, 'Kontantdelen skapar fakturautkast');
select is((select count(*)::int from sponsor.deal_deliverables), 3, 'Paketet genererar en leveranschecklista');
select is((select due_on from sponsor.deal_deliverables where type_key = 'logo_web'),
  '2027-07-06'::date, 'Leveransfristen räknas från lokalt eventdatum');
select is((select array_agg(stage::text order by stage) from sponsor.deal_stage_history),
  array['lead','contacted','avtal_klart'], 'Stadiehistorik skapas av trigger');
select throws_ok($$delete from sponsor.deal_stage_history$$, '42501', null, 'Säljaren får inte radera stadiehistoriken');
select is((select count(*)::int from pub.sponsors), 0, 'Onboarding publicerar ingenting');

insert into sponsor.sponsor_logo_versions (
  id, event_id, sponsorship_id, original_path, original_mime, original_bytes, alt_text
)
select '10000000-0000-0000-0000-000000000071', event_id, id,
  'events/' || event_id || '/sponsors/' || id || '/original.svg', 'image/svg+xml', 503, 'Testpartner'
from sponsor.sponsorships where slug = 'testpartner';
select ok(sponsor.can_access_logo_original((select original_path from sponsor.sponsor_logo_versions), true),
  'Säljaren får ladda upp en originalfil inom sitt sponsorskap');
select ok(not sponsor.can_access_logo_original('events/fel-event/sponsors/../../original.svg', true),
  'Ogiltiga filsökvägar nekas utan undantag');
select throws_ok($$update sponsor.sponsor_logo_versions set width = 800$$,
  '42501', null, 'Säljaren kan inte ange resultatet från filbearbetningen');

set local role service_role;
update sponsor.sponsor_logo_versions
set public_path = 'events/' || event_id || '/sponsors/' || sponsorship_id || '/' || id || '.webp',
  public_mime = 'image/webp', public_bytes = 403, width = 800, height = 500;
reset role;

do $$
begin
  if to_regclass('storage.objects') is not null then
    insert into storage.objects (bucket_id, name)
    select 'sponsor-public', public_path from sponsor.sponsor_logo_versions;
  end if;
end;
$$;

set local role authenticated;

select throws_ok($$update sponsor.sponsor_logo_versions set status = 'published'$$,
  '42501', null, 'Säljaren får inte godkänna logotypen');
select throws_ok($$update sponsor.sponsorships set status = 'published' where slug = 'testpartner'$$,
  '42501', null, 'Säljaren får inte publicera sponsorskapet direkt');

select pg_temp.set_sponsor_jwt('10000000-0000-0000-0000-000000000003');
select is((select count(*)::int from sponsor.sponsor_contacts), 0, 'Redaktören kan inte läsa CRM-kontakter');
select lives_ok($$update cms.sponsor_versions set logo_version_id = '10000000-0000-0000-0000-000000000071',
  review_state = 'in_review' where version_no = 1$$, 'Redaktören kan redigera och skicka utkast till granskning');
select is((select array_agg(code order by code) from sponsor.sponsorship_readiness(
  (select id from cms.sponsor_versions where version_no = 1))), array['delivery_pending','logo_missing'],
  'Redaktören kan se publiceringshinder utan åtkomst till CRM-underlag');
select throws_ok($$select sponsor.approve_version((select id from cms.sponsor_versions where version_no = 1), now())$$,
  '42501', null, 'Redaktören nekas publicerings-RPC');
select throws_ok($$update cms.sponsor_versions set status = 'published', review_state = 'approved', go_live_at = now()$$,
  '42501', null, 'Redaktören kan inte kringgå RPC med direkt UPDATE');
select throws_ok($$update cms.sponsor_versions set display_name = 'Ogranskad ändring'$$,
  '23514', null, 'Innehåll under granskning är låst');

select pg_temp.set_sponsor_jwt('10000000-0000-0000-0000-000000000002');
select throws_ok($$select sponsor.approve_version((select id from cms.sponsor_versions where version_no = 1), now())$$,
  '23514', null, 'Publiceraren blockeras när logotypen inte är godkänd');
select lives_ok($$update sponsor.sponsor_logo_versions set status = 'published'$$,
  'Publiceraren kan godkänna logotypversionen');
select throws_ok($$select sponsor.approve_version((select id from cms.sponsor_versions where version_no = 1), now())$$,
  '23514', null, 'Publiceraren blockeras tills obligatorisk leverans är godkänd');
update sponsor.deal_deliverables set status = 'approved' where required_for_publish;

select lives_ok($$select sponsor.approve_version((select id from cms.sponsor_versions where version_no = 1),
  now() + interval '1 day')$$, 'Publiceraren kan schemalägga en godkänd version');
select is((select count(*)::int from pub.sponsors), 0, 'Framtida go_live_at håller godkänd version dold');
select ok(sponsor.rollback_to_version((select id from sponsor.sponsorships where slug = 'testpartner'), 1) is not null,
  'Tidigare version kan kopieras till nytt utkast');
update cms.sponsor_versions set review_state = 'in_review', display_name = 'Godkänd testpartner' where version_no = 2;
select pg_temp.set_sponsor_jwt('10000000-0000-0000-0000-000000000005');
insert into sponsor.sponsor_settings (event_id, require_four_eyes)
values ('10000000-0000-0000-0000-000000000011', true);
select pg_temp.set_sponsor_jwt('10000000-0000-0000-0000-000000000002');
select throws_ok($$select sponsor.approve_version((select id from cms.sponsor_versions where version_no = 2), now())$$,
  '42501', null, 'Fyra ögon hindrar godkännande av eget utkast');
select pg_temp.set_sponsor_jwt('10000000-0000-0000-0000-000000000005');
select lives_ok($$select sponsor.approve_version((select id from cms.sponsor_versions where version_no = 2), now())$$,
  'En andra granskare kan publicera versionen direkt');

set local role anon;
select is((select array_agg(name) from pub.sponsors), array['Godkänd testpartner'], 'Anon ser den godkända liveversionen');
select is((select count(*)::int from pub.sponsor_logos where public_mime = 'image/webp' and not is_dark), 1,
  'Anon ser bearbetad rasterfil med publik metadata');
select is((select count(*)::int from pub.sponsor_placements where surface = 'sponsor_list'), 1,
  'Anon ser placeringen för den godkända nivån');
select ok(not has_table_privilege('anon', 'pub.sponsors', 'INSERT, UPDATE, DELETE'),
  'Anon kan inte ändra den publika vyn');

set local role authenticated;
update core.events set stage = 'finished' where id = '10000000-0000-0000-0000-000000000011';
select is((select count(*)::int from pub.sponsors), 0, 'Avslutade event försvinner från sponsorvyn');
update core.events set stage = 'announced' where id = '10000000-0000-0000-0000-000000000011';

select pg_temp.set_sponsor_jwt('10000000-0000-0000-0000-000000000001');
set local role authenticated;
select lives_ok($$update sponsor.sponsor_deals set stage = 'lost', lost_reason = 'other'
  where id = '10000000-0000-0000-0000-000000000041'$$, 'Säljaren kan registrera hävt avtal utan publiceringsbehörighet');
select is((select needs_attention from sponsor.sponsor_deals), 'deal_reverted', 'Hävd affär flaggas för granskning');
select is((select count(*)::int from pub.sponsors), 1, 'Hävd affär avpublicerar inte automatiskt');
select throws_ok($$select sponsor.hide_sponsorship((select id from pub.sponsors), 'Intern uppgift')$$,
  '42501', null, 'Säljaren kan inte dölja en liveversion');

select pg_temp.set_sponsor_jwt('10000000-0000-0000-0000-000000000002');
select lives_ok($$select sponsor.hide_sponsorship((select id from pub.sponsors), 'Avtal hävt')$$,
  'Publiceraren kan omedelbart dölja sponsorskapet');
select is((select count(*)::int from pub.sponsors), 0, 'Ett dolt sponsorskap försvinner från pub.sponsors');
select is((select count(*)::int from pub.sponsor_logos), 0, 'Döljning tar även bort logotypen ur den publika vyn');
select lives_ok($$select sponsor.unhide_sponsorship((select id from sponsor.sponsorships where slug = 'testpartner'))$$,
  'Publiceraren kan häva döljningen');
select is((select count(*)::int from pub.sponsors), 1, 'Godkänd version visas efter hävd döljning');
update sponsor.sponsorships set unpublish_at = now() where slug = 'testpartner';
select is((select count(*)::int from pub.sponsors), 0, 'Passerad avpubliceringstid döljer sponsorskapet');

select pg_temp.set_sponsor_jwt('10000000-0000-0000-0000-000000000005');
select ok((select count(*) > 0 from audit.revisions where table_name = 'sponsor_versions'),
  'Innehållsversioner sparas i den gemensamma revisionsloggen');
select ok(not exists (select 1 from audit.log where table_name = 'sponsor_contacts'
  and (new_data ?| array['name','email','phone'] or old_data ?| array['name','email','phone'])),
  'Kontaktpersonens namn, e-post och telefon utelämnas från audit');
reset role;

select * from finish();
rollback;
