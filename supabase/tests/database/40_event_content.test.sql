begin;
create extension if not exists pgtap with schema extensions;
set local search_path = extensions, public;

select plan(33);

create function pg_temp.fixture(n integer) returns uuid language sql immutable as $$
  select ('41000000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid
$$;
create function pg_temp.login(n integer, aal text default 'aal2') returns void language sql as $$
  select set_config('request.jwt.claims',
    jsonb_build_object('sub', pg_temp.fixture(n), 'role', 'authenticated', 'aal', aal)::text, true);
$$;

insert into auth.users (id, email, raw_app_meta_data)
select pg_temp.fixture(n), n || '@cms.test.invalid', '{"kind":"admin"}'
from generate_series(1, 4) as n;
insert into core.events (id, slug, year, name, starts_at, ends_at, stage) values
  (pg_temp.fixture(11), 'innehall', 2060, 'Webbinnehåll', now(), now() + interval '1 day', 'announced'),
  (pg_temp.fixture(12), 'innehall-dolt', 2061, 'Dolt', now(), now() + interval '1 day', 'draft');
insert into core.role_assignments (profile_id, role_id, event_id)
select pg_temp.fixture(a.n), r.id, pg_temp.fixture(a.event)
from (values (1, 'content_editor', 11), (2, 'content_publisher', 11), (2, 'content_publisher', 12),
             (3, 'content_publisher', 12), (4, 'event_admin', 11)) a(n, role_key, event)
join core.roles r on r.key = a.role_key;

insert into cms.content_pages (id, event_id, kind) values (pg_temp.fixture(20), pg_temp.fixture(12), 'news');
insert into cms.content_page_locales (id, event_id, page_id, slug)
values (pg_temp.fixture(30), pg_temp.fixture(12), pg_temp.fixture(20), 'dold-nyhet');
insert into cms.content_versions (id, event_id, locale_id, title, blocks)
values (pg_temp.fixture(40), pg_temp.fixture(12), pg_temp.fixture(30), 'Dold nyhet', '[{"type":"text","props":{}}]');

select pg_temp.login(1);
set local role authenticated;
select lives_ok($$insert into cms.content_pages (id, event_id, kind) values
  (pg_temp.fixture(21), pg_temp.fixture(11), 'page'),
  (pg_temp.fixture(22), pg_temp.fixture(11), 'news'),
  (pg_temp.fixture(23), pg_temp.fixture(11), 'faq_item')$$, 'Redaktören kan skapa sidor, nyheter och FAQ');
select throws_ok($$insert into cms.content_pages (event_id, kind) values (pg_temp.fixture(12), 'page')$$,
  '42501', null, 'Redaktören får inte skapa innehåll över eventgränsen');
select throws_ok($$insert into cms.content_page_locales (event_id, page_id, locale, slug)
  values (pg_temp.fixture(11), pg_temp.fixture(20), 'en', 'fel')$$,
  '23503', null, 'En språkpost måste tillhöra ett innehåll i samma event');
insert into cms.content_page_locales (id, event_id, page_id, locale, slug) values
  (pg_temp.fixture(31), pg_temp.fixture(11), pg_temp.fixture(21), 'sv', 'startsida'),
  (pg_temp.fixture(32), pg_temp.fixture(11), pg_temp.fixture(21), 'en', 'home'),
  (pg_temp.fixture(33), pg_temp.fixture(11), pg_temp.fixture(22), 'sv', 'nyhet'),
  (pg_temp.fixture(34), pg_temp.fixture(11), pg_temp.fixture(23), 'sv', 'fragor');
insert into cms.content_versions (id, event_id, locale_id, title, blocks) values
  (pg_temp.fixture(41), pg_temp.fixture(11), pg_temp.fixture(31), 'Välkommen', '[{"type":"hero","props":{"heading":"Välkommen"}}]'),
  (pg_temp.fixture(42), pg_temp.fixture(11), pg_temp.fixture(32), 'Welcome', '[{"type":"text","props":{}}]'),
  (pg_temp.fixture(43), pg_temp.fixture(11), pg_temp.fixture(33), 'Nyhet', '[{"type":"image","props":{}}]'),
  (pg_temp.fixture(44), pg_temp.fixture(11), pg_temp.fixture(34), 'När öppnar ni?', '[{"type":"text","props":{"text":"Klockan tio"}}]');
select is((select author_id from cms.content_versions where id = pg_temp.fixture(41)),
  pg_temp.fixture(1), 'Versionsförfattaren kommer från anroparens identitet');
select throws_ok($$insert into cms.content_versions (event_id, locale_id, author_id, title, blocks)
  values (pg_temp.fixture(11), pg_temp.fixture(31), pg_temp.fixture(2), 'Förfalskad', '[]')$$,
  '42501', null, 'Redaktören kan inte förfalska författare');
select throws_ok($$update cms.content_versions set title = 'Överskriven' where id = pg_temp.fixture(41)$$,
  '42501', null, 'Versioner kan inte skrivas över');
select throws_ok($$update cms.content_page_locales set slug = 'ny-hemlig-sokvag' where id = pg_temp.fixture(31)$$,
  '42501', null, 'En redaktör kan inte ändra den publika sökvägen via språkposten');
select throws_ok($$select cms.publish_page_locale(pg_temp.fixture(41))$$,
  '42501', null, 'Redaktören får inte publicera');
select throws_ok($$select cms.submit_content_version(pg_temp.fixture(40))$$,
  '42501', null, 'Ett utkast i ett annat event kan inte skickas in');
select lives_ok($$select cms.submit_content_version(pg_temp.fixture(41))$$, 'Redaktören skickar en version till granskning');
select lives_ok($$select cms.submit_content_version(pg_temp.fixture(41))$$, 'Ett omförsök skapar ingen dubbel granskning');
select is((select count(*)::integer from cms.content_reviews where version_id = pg_temp.fixture(41)),
  1, 'Granskningen är unik per version');
select cms.submit_content_version(pg_temp.fixture(43));
select cms.submit_content_version(pg_temp.fixture(44));

select pg_temp.login(3);
select throws_ok($$select cms.review_content_version(pg_temp.fixture(41), true)$$,
  '42501', null, 'En publicerare i fel event nekas');
select pg_temp.login(2, 'aal1');
select throws_ok($$select cms.review_content_version(pg_temp.fixture(41), true)$$,
  '42501', null, 'Granskning för publicering kräver MFA');
select pg_temp.login(2);
select throws_ok($$select cms.publish_page_locale(pg_temp.fixture(41))$$,
  '23514', null, 'Publiceraren kan inte hoppa över godkännandet');
select throws_ok($$select cms.review_content_version(pg_temp.fixture(43), true)$$,
  '23514', null, 'Ett bildblock utan alternativtext kan inte godkännas');
select lives_ok($$select cms.review_content_version(pg_temp.fixture(43), false, 'Lägg till alternativtext')$$,
  'Publiceraren kan begära ändringar med en motivering');
select throws_ok($$select cms.publish_page_locale(pg_temp.fixture(43))$$, '23514', null,
  'En version som behöver ändringar kan inte publiceras');

insert into cms.content_versions (id, event_id, locale_id, based_on_version_id, title, blocks)
values (pg_temp.fixture(45), pg_temp.fixture(11), pg_temp.fixture(33), pg_temp.fixture(43), 'Nyhet',
  '[{"type":"image","props":{"alt":"En lastbil vid entrén"}}]');
select cms.submit_content_version(pg_temp.fixture(45));
select cms.review_content_version(pg_temp.fixture(45), true);
select cms.publish_page_locale(pg_temp.fixture(45));
select cms.submit_content_version(pg_temp.fixture(40));
select cms.review_content_version(pg_temp.fixture(40), true);
select cms.publish_page_locale(pg_temp.fixture(40));
select cms.review_content_version(pg_temp.fixture(44), true);
select cms.publish_page_locale(pg_temp.fixture(44));

insert into cms.content_pages (id, event_id, kind) values (pg_temp.fixture(24), pg_temp.fixture(11), 'hero');
insert into cms.content_page_locales (id, event_id, page_id, slug)
values (pg_temp.fixture(35), pg_temp.fixture(11), pg_temp.fixture(24), 'hero');
insert into cms.content_versions (id, event_id, locale_id, title, blocks)
values (pg_temp.fixture(46), pg_temp.fixture(11), pg_temp.fixture(35), 'Nästa Truckmeet', '[{"type":"hero","props":{}}]');
select cms.submit_content_version(pg_temp.fixture(46));
select throws_ok($$select cms.review_content_version(pg_temp.fixture(46), true)$$,
  '42501', null, 'En författare får inte själv godkänna hero-innehåll med standardregeln');
select pg_temp.login(4);
select cms.review_content_version(pg_temp.fixture(46), true);
select cms.publish_page_locale(pg_temp.fixture(46));
select cms.review_content_version(pg_temp.fixture(41), true);
select is((select count(*)::integer from pub.content where slug = 'startsida'), 0,
  'En godkänd version blir synlig först vid publicering');
select lives_ok($$select cms.publish_page_locale(pg_temp.fixture(41))$$, 'En godkänd sida kan publiceras');
select lives_ok($$select cms.publish_page_locale(pg_temp.fixture(41))$$, 'Publicering av samma version kan upprepas');
select is((select count(*)::integer from audit.log where table_name = 'content_published'
  and row_id = pg_temp.fixture(31)::text and actor_id = pg_temp.fixture(4) and event_id = pg_temp.fixture(11)),
  1, 'Publiceringen loggas en gång med aktör och event');

select pg_temp.login(1);
insert into cms.content_versions (id, event_id, locale_id, based_on_version_id, title, blocks)
values (pg_temp.fixture(47), pg_temp.fixture(11), pg_temp.fixture(31), pg_temp.fixture(41), 'Förhandsmaterial',
  '[{"type":"hero","props":{"heading":"Utkast"}}]');
select cms.submit_content_version(pg_temp.fixture(47));
reset role;
select set_config('request.jwt.claims', '{}', true);
set local role anon;
select is((select array_agg(title) from pub.content where kind = 'page'), array['Välkommen'],
  'Ett nytt utkast och en opublicerad översättning lämnar den tidigare publiceringen intakt');
select is((select array_agg(title) from pub.content_news), array['Nyhet'], 'Nyhetsvyn döljer innehåll från eventutkast');
select is((select array_agg(title) from pub.faq), array['När öppnar ni?'], 'FAQ-vyn visar publicerade frågor');
select is((select array_agg(title) from pub.hero), array['Nästa Truckmeet'], 'Hero-vyn visar publicerade hero-block');
select throws_ok($$select * from cms.content_published$$, '42501', null, 'Anon når inte ens den publicerade bastabellen');
select throws_ok($$select cms.unpublish_page_locale(pg_temp.fixture(31))$$, '42501', null, 'Anon kan inte avpublicera');
reset role;

select pg_temp.login(4);
set local role authenticated;
select cms.review_content_version(pg_temp.fixture(47), true);
select cms.publish_page_locale(pg_temp.fixture(47));
select is((select title from pub.content where slug = 'startsida'), 'Förhandsmaterial', 'En ny publicering ersätter ögonblicksbilden');
select cms.publish_page_locale(pg_temp.fixture(41));
select is((select title from pub.content where slug = 'startsida'), 'Välkommen', 'En tidigare godkänd version kan återpubliceras');
select cms.unpublish_page_locale(pg_temp.fixture(31));
select is((select count(*)::integer from pub.content where slug = 'startsida'), 0, 'Avpublicering döljer endast ögonblicksbilden');
select is((select count(*)::integer from cms.content_versions where locale_id = pg_temp.fixture(31)), 2,
  'Båda versionerna finns kvar efter avpublicering');
reset role;

select * from finish();
rollback;
