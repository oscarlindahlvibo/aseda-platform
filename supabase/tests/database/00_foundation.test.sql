begin;
create extension if not exists pgtap with schema extensions;
set local search_path = extensions, public;

select plan(46);

insert into auth.users (id, email, raw_app_meta_data, raw_user_meta_data) values
  ('00000000-0000-0000-0000-000000000001', 'redaktor@test.invalid', '{"kind":"admin"}', '{}'),
  ('00000000-0000-0000-0000-000000000002', 'publicerare@test.invalid', '{"kind":"admin"}', '{}'),
  ('00000000-0000-0000-0000-000000000003', 'superadmin@test.invalid', '{"kind":"admin"}', '{}'),
  ('00000000-0000-0000-0000-000000000004', 'display@test.invalid', '{"kind":"device"}', '{}'),
  ('00000000-0000-0000-0000-000000000005', 'eventadmin@test.invalid', '{"kind":"admin"}', '{}'),
  ('00000000-0000-0000-0000-000000000006', 'besokare@test.invalid', '{"kind":"okänd"}', '{"kind":"admin"}'),
  ('00000000-0000-0000-0000-000000000007', 'sparrad@test.invalid', '{"kind":"admin"}', '{}');

insert into core.events (id, slug, year, name, starts_at, ends_at, stage) values
  ('00000000-0000-0000-0000-000000000011', 'test-2027', 2027, 'Test', now(), now() + interval '1 day', 'announced'),
  ('00000000-0000-0000-0000-000000000012', 'test-2028', 2028, 'Testutkast', now(), now() + interval '1 day', 'draft');

insert into core.role_assignments (profile_id, role_id, event_id, valid_from, valid_to, revoked_at)
select a.profile_id::uuid, r.id, a.event_id::uuid,
       coalesce(a.valid_from, now()), a.valid_to, a.revoked_at
from (values
  ('00000000-0000-0000-0000-000000000001', 'content_editor', '00000000-0000-0000-0000-000000000011', null::timestamptz, null::timestamptz, null::timestamptz),
  ('00000000-0000-0000-0000-000000000001', 'content_publisher', '00000000-0000-0000-0000-000000000011', now() - interval '2 days', now() - interval '1 day', null),
  ('00000000-0000-0000-0000-000000000001', 'content_publisher', '00000000-0000-0000-0000-000000000011', null, null, now()),
  ('00000000-0000-0000-0000-000000000001', 'content_publisher', '00000000-0000-0000-0000-000000000012', now() + interval '1 day', null, null),
  ('00000000-0000-0000-0000-000000000002', 'content_publisher', '00000000-0000-0000-0000-000000000011', null, null, null),
  ('00000000-0000-0000-0000-000000000003', 'super_admin', null, null, null, null),
  ('00000000-0000-0000-0000-000000000004', 'display_kitchen', '00000000-0000-0000-0000-000000000011', null, null, null),
  ('00000000-0000-0000-0000-000000000005', 'event_admin', null, null, null, null),
  ('00000000-0000-0000-0000-000000000007', 'content_publisher', null, null, null, null)
) as a(profile_id, role_key, event_id, valid_from, valid_to, revoked_at)
join core.roles r on r.key = a.role_key;

update core.profiles set active = false where id = '00000000-0000-0000-0000-000000000007';
insert into bar.kitchen_orders (event_id, order_number) values
  ('00000000-0000-0000-0000-000000000011', '1'),
  ('00000000-0000-0000-0000-000000000012', '2');

insert into core.organizations (id, slug, name) values
  ('00000000-0000-0000-0000-000000000021', 'synlig', 'Synlig sponsor'),
  ('00000000-0000-0000-0000-000000000022', 'utkast', 'Sponsorutkast');
insert into sponsor.sponsorships (event_id, organization_id, status, internal_note)
values ('00000000-0000-0000-0000-000000000011', '00000000-0000-0000-0000-000000000022', 'draft', 'Intern');

create function pg_temp.set_jwt(p_user uuid, p_aal text default 'aal2')
returns void language sql as $$
  select set_config('request.jwt.claims',
    jsonb_build_object('sub', p_user, 'role', 'authenticated', 'aal', p_aal)::text, true);
$$;

do $$
declare
  event constant uuid := '00000000-0000-0000-0000-000000000011';
  organization constant uuid := '00000000-0000-0000-0000-000000000021';
  publisher constant uuid := '00000000-0000-0000-0000-000000000003';
  logo constant uuid := '00000000-0000-0000-0000-000000000023';
  company uuid;
  deal uuid;
  sponsorship uuid;
  version uuid;
  logo_path text;
begin
  if to_regclass('cms.sponsor_versions') is null then
    insert into sponsor.sponsorships (event_id, organization_id, status, internal_note)
    values (event, organization, 'published', 'Intern');
    return;
  end if;

  perform pg_temp.set_jwt(publisher);
  insert into sponsor.sponsor_companies (event_id, organization_id, name, slug)
  values (event, organization, 'Synlig sponsor', 'synlig') returning id into company;
  insert into sponsor.sponsor_deals (event_id, company_id, package_id, owner_id, stage, manual_evidence_path)
  select event, company, p.id, publisher, 'avtal_klart', 'avtal/bevis.pdf'
  from sponsor.packages p where p.event_id = event and p.code = 'gold'
  returning id into strict deal;
  select s.id into strict sponsorship from sponsor.sponsorships s where s.deal_id = deal;
  logo_path := 'events/' || event || '/sponsors/' || sponsorship || '/' || logo || '.png';

  insert into sponsor.sponsor_logo_versions (
    id, event_id, sponsorship_id, original_path, original_mime, original_bytes,
    public_path, public_mime, public_bytes, width, height, alt_text
  ) values (
    logo, event, sponsorship, 'events/' || event || '/sponsors/' || sponsorship || '/original.png',
    'image/png', 500, logo_path, 'image/png', 300, 400, 300, 'Synlig sponsor'
  );
  if to_regclass('storage.objects') is not null then
    insert into storage.objects (bucket_id, name) values ('sponsor-public', logo_path);
  end if;
  update sponsor.sponsor_logo_versions set status = 'published' where id = logo;
  update sponsor.deal_deliverables set status = 'approved' where deal_id = deal and required_for_publish;
  update cms.sponsor_versions set logo_version_id = logo, review_state = 'in_review'
  where sponsorship_id = sponsorship returning id into strict version;
  perform sponsor.approve_version(version, now() - interval '1 minute');
  perform set_config('request.jwt.claims', '{}', true);
end;
$$;

select is((select count(*)::int from core.profiles), 7, 'Auth-triggern skapar profiler');
select is((select kind::text from core.profiles where id = '00000000-0000-0000-0000-000000000006'),
  'visitor', 'Okänd appmetadata och användarsatt adminmetadata ger besökarprofil');
select is((select count(*)::int from pg_class c join pg_namespace n on n.oid = c.relnamespace
  where n.nspname in ('core','event','cms','staff','bar','sponsor','ticketing','truck','audit','pub','private')
    and c.relkind in ('r', 'p') and not c.relrowsecurity), 0, 'Alla bastabeller har RLS');
select is((select count(*)::int from pg_class c join pg_namespace n on n.oid = c.relnamespace
  where n.nspname in ('core','event','cms','staff','bar','sponsor','ticketing','truck','audit','pub','private')
    and c.relkind in ('r', 'p')
    and (has_table_privilege('anon', c.oid, 'SELECT, INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER')
      or has_any_column_privilege('anon', c.oid, 'SELECT, INSERT, UPDATE, REFERENCES'))),
  0, 'Anon har varken tabell- eller kolumngrants för bastabeller');
select ok(not has_schema_privilege('anon', 'core', 'USAGE'), 'Anon saknar schemaåtkomst till core');
select ok(not has_schema_privilege('authenticated', 'private', 'USAGE'), 'Klienter saknar schemaåtkomst till private');

set local role anon;
select throws_ok($$select * from core.events$$, '42501', null, 'Anon nekas direktläsning av event');
select throws_ok($$select * from cms.news_articles$$, '42501', null, 'Anon nekas direktläsning av CMS');
select is((select count(*)::int from pub.events), 1, 'Anon ser endast event som lämnat utkaststadiet');
select is((select array_agg(slug order by slug) from pub.sponsors), array['synlig'],
  'Anon ser den publicerade sponsorn och inget sponsorutkast');
select is((select array_agg(column_name::text order by ordinal_position) from information_schema.columns
  where table_schema = 'pub' and table_name = 'sponsors'),
  array['id','event_id','name','slug','website','description','logo_id','tier_slug','tier_name','tier_rank','sort_order'],
  'Den publika sponsorvyn innehåller bara godkända kolumner');
select throws_ok($$update pub.events set name = 'ändrat'$$, '42501', null, 'Anon får inte skriva till publika vyer');
reset role;

select pg_temp.set_jwt('00000000-0000-0000-0000-000000000001', 'aal1');
set local role authenticated;
select ok(not core.has_permission('cms.write', '00000000-0000-0000-0000-000000000011'),
  'Roll som kräver MFA nekas med aal1');
select pg_temp.set_jwt('00000000-0000-0000-0000-000000000001');
select ok(core.has_permission('cms.write', '00000000-0000-0000-0000-000000000011'),
  'Redaktören har skrivrätt för sitt event vid aal2');
select ok(not core.has_permission('cms.write', '00000000-0000-0000-0000-000000000012'),
  'Eventtilldelning gäller bara rätt event');
select ok(not core.has_permission('cms.write'), 'Eventtilldelning ger ingen global behörighet');
select ok(not core.has_permission('cms.publish', '00000000-0000-0000-0000-000000000011'),
  'Utgångna och återkallade tilldelningar ger ingen rätt');
select ok(not core.has_permission('cms.publish', '00000000-0000-0000-0000-000000000012'),
  'Framtida tilldelningar ger ingen rätt före starttiden');
select lives_ok($$insert into cms.news_articles (event_id, slug, title)
  values ('00000000-0000-0000-0000-000000000011', 'nyhet', 'Utkast')$$, 'Redaktören kan skapa utkast');
select throws_ok($$insert into cms.news_articles (event_id, slug, title, status)
  values ('00000000-0000-0000-0000-000000000011', 'direkt', 'Nyhet', 'published')$$,
  '42501', null, 'Redaktören får inte skapa en direktpublicerad nyhet');
select throws_ok($$update cms.news_articles set status = 'published' where slug = 'nyhet'$$,
  '42501', null, 'Redaktören får inte publicera ett utkast');
select is((select count(*)::int from pub.news), 0, 'Utkastet är dolt i pub.news');
select is((select count(*)::int from audit.revisions where schema_name = 'sponsor'), 0,
  'En CMS-redaktör kan inte läsa interna sponsorrevisioner');

select pg_temp.set_jwt('00000000-0000-0000-0000-000000000007');
select ok(not core.has_permission('cms.publish'), 'Spärrad profil saknar behörighet även vid aal2');
select pg_temp.set_jwt('00000000-0000-0000-0000-000000000002');
select lives_ok($$update cms.news_articles set status = 'published' where slug = 'nyhet'$$,
  'Publiceraren kan publicera inom sitt event');
select ok((select published_at is not null from cms.news_articles where slug = 'nyhet'),
  'Publicering sätter published_at');
select pg_temp.set_jwt('00000000-0000-0000-0000-000000000001');
select throws_ok($$update cms.news_articles set status = 'archived' where slug = 'nyhet'$$,
  '42501', null, 'Redaktören får inte avpublicera');
select throws_ok($$update cms.news_articles set title = 'Ogranskad rubrik' where slug = 'nyhet'$$,
  '42501', null, 'Redaktören får inte ändra en redan publicerad rubrik');
reset role;

set local role anon;
select is((select count(*)::int from pub.news), 1, 'Anon ser den publicerade nyheten');
select is((select title from pub.news where slug = 'nyhet'), 'Utkast', 'Den ogranskade rubriken blev aldrig publik');
reset role;

select pg_temp.set_jwt('00000000-0000-0000-0000-000000000005');
set local role authenticated;
select throws_ok($$insert into core.role_assignments (profile_id, role_id)
  select '00000000-0000-0000-0000-000000000005', id from core.roles where key = 'super_admin'$$,
  '42501', null, 'Eventadmin får inte tilldela sig superadminrollen');
select throws_ok($$delete from core.role_assignments
  where profile_id = '00000000-0000-0000-0000-000000000003'$$,
  '42501', null, 'Eventadmin får inte ta bort en superadmintilldelning');

select pg_temp.set_jwt('00000000-0000-0000-0000-000000000004', 'aal1');
select is((select count(*)::int from bar.kitchen_orders), 1, 'Köksskärmen ser order i sitt event');
select throws_ok($$insert into bar.kitchen_orders (event_id, order_number)
  values ('00000000-0000-0000-0000-000000000011', '3')$$,
  '42501', null, 'Köksskärmen får inte skapa order');
update bar.kitchen_orders set status = 'collected';
select is((select status from bar.kitchen_orders where order_number = '1'), 'ready',
  'Köksskärmen får inte uppdatera order');
select throws_ok($$select secret_hash from core.devices$$, '42501', null, 'Klienter får inte läsa enhetshemligheter');

select pg_temp.set_jwt('00000000-0000-0000-0000-000000000003');
select ok(core.has_permission('cms.publish', '00000000-0000-0000-0000-000000000012'),
  'Globalt jokertecken ger behörighet även för andra event');
select is((select count(*)::int from audit.log where schema_name = 'cms' and table_name = 'news_articles'),
  2, 'Audit loggar skapande och publicering');
select is((select array_agg(version order by version) from audit.revisions
  where schema_name = 'cms' and table_name = 'news_articles'),
  array[1, 2], 'Revisioner numreras per rad');
select throws_ok($$update audit.log set row_id = 'manipulerad'$$,
  '42501', null, 'Även superadmin via klientroll nekas UPDATE på audit');
select throws_ok($$delete from audit.log$$, '42501', null, 'Klientrollen nekas DELETE på audit');
reset role;

select throws_ok($$update audit.log set row_id = 'manipulerad'$$,
  'P0001', 'audit.log är append-only', 'Audit-triggern stoppar UPDATE även som databasägare');
select throws_ok($$delete from audit.log$$,
  'P0001', 'audit.log är append-only', 'Audit-triggern stoppar DELETE även som databasägare');
select throws_ok($$truncate audit.log$$,
  'P0001', 'audit.log är append-only', 'Audit-triggern stoppar TRUNCATE');
select throws_ok($$delete from audit.revisions$$,
  'P0001', 'audit.revisions är append-only', 'Revisionshistoriken stoppar DELETE');
select throws_ok($$truncate audit.revisions$$,
  'P0001', 'audit.revisions är append-only', 'Revisionshistoriken stoppar TRUNCATE');

select * from finish();
rollback;
