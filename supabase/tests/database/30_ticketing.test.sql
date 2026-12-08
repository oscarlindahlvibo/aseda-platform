begin;
create extension if not exists pgtap with schema extensions;
set local search_path = extensions, pg_catalog;
select plan(112);

insert into core.events(id, slug, year, name, stage, starts_at, ends_at) values
  ('30000000-0000-0000-0000-000000000001', 'biljett-test', 2081, 'Biljettprov', 'announced', '2081-01-01', '2081-01-02'),
  ('30000000-0000-0000-0000-000000000002', 'annat-biljett-test', 2082, 'Annat biljettprov', 'announced', '2082-01-01', '2082-01-02');
insert into auth.users(id, email, email_confirmed_at, raw_app_meta_data) values
  ('30000000-0000-0000-0000-000000000011', 'Kopare@example.test', now(), '{}'),
  ('30000000-0000-0000-0000-000000000012', 'moderator@example.test', now(), '{}'),
  ('30000000-0000-0000-0000-000000000013', 'gast@example.test', now(), '{}'),
  ('30000000-0000-0000-0000-000000000014', 'overifierad@example.test', null, '{}'),
  ('30000000-0000-0000-0000-000000000015', 'biljett@example.test', now(), '{"kind":"admin"}'),
  ('30000000-0000-0000-0000-000000000016', 'personal@example.test', now(), '{}');
insert into core.role_assignments(profile_id, role_id, event_id)
select profile_id, r.id, '30000000-0000-0000-0000-000000000001'
from (values
  ('30000000-0000-0000-0000-000000000011'::uuid, 'truck_moderator'),
  ('30000000-0000-0000-0000-000000000012'::uuid, 'truck_moderator'),
  ('30000000-0000-0000-0000-000000000015'::uuid, 'ticket_admin'),
  ('30000000-0000-0000-0000-000000000016'::uuid, 'staff_manager')
) as x(profile_id, role_key)
join core.roles r on r.key = x.role_key;

insert into ticketing.pretix_events(id, event_id, label, base_url, organizer_slug, event_slug, mode)
values
  ('30000000-0000-0000-0000-000000000021', '30000000-0000-0000-0000-000000000001',
    'Biljettprov', 'https://pretix.example.test', 'prov', 'live', 'live'),
  ('30000000-0000-0000-0000-000000000022', '30000000-0000-0000-0000-000000000002',
    'Annat biljettprov', 'https://pretix.example.test', 'prov', 'test', 'test');

create function pg_temp.apply_order(p_version timestamptz, p_code text, p_email text,
  p_status text, p_test boolean, p_positions jsonb)
returns boolean language sql set search_path = '' as $$
  select ticketing.pretix_apply_order('30000000-0000-0000-0000-000000000021',
    jsonb_build_object('pretix_order_id', p_code, 'email', p_email, 'status_code', p_status,
      'testmode', p_test, 'currency', 'SEK', 'total', 100, 'pretix_last_modified', p_version, 'secret', 'hemligt'),
    p_positions)
$$;

create function pg_temp.truck_positions(p_brand text, p_consent text default 'True')
returns jsonb language sql as $$
  select jsonb_build_array(jsonb_build_object(
    'pretix_position_id', 101, 'positionid', 1, 'item_id', 1, 'price', 100,
    'attendee_email', 'gast@example.test', 'secret', 'hemligt',
    'answers', jsonb_build_array(
      jsonb_build_object('question_identifier', 'truck_company', 'answer', '  Åkeriet  '),
      jsonb_build_object('question_identifier', 'truck_driver', 'answer', '<b>Föraren</b>'),
      jsonb_build_object('question_identifier', 'truck_registration', 'answer', 'abc 123'),
      jsonb_build_object('question_identifier', 'truck_brand', 'answer', p_brand),
      jsonb_build_object('question_identifier', 'truck_model', 'answer', 'R500'),
      jsonb_build_object('question_identifier', 'truck_model_year', 'answer', '2005'),
      jsonb_build_object('question_identifier', 'truck_public_consent', 'answer', p_consent),
      jsonb_build_object('question_identifier', 'truck_public_registration', 'answer', 'false'),
      jsonb_build_object('question_identifier', 'kostpreferens', 'answer', 'hemligt'))))
$$;

set local role service_role;
select ok(ticketing.pretix_apply_catalog('30000000-0000-0000-0000-000000000021', now(),
  '{"is_live":true,"testmode":false}',
  '[{"pretix_item_id":1,"name":"Truck","default_price":100,"currency":"SEK"},
    {"pretix_item_id":2,"name":"Besökare","default_price":100,"currency":"SEK"},
    {"pretix_item_id":3,"name":"Dold","default_price":0,"currency":"SEK","hidden":true}]',
  '[{"pretix_item_id":2,"pretix_variation_id":21,"name":"Fredag","price":80},
    {"pretix_item_id":2,"pretix_variation_id":22,"name":"Lördag","price":90}]',
  '[{"pretix_list_id":10,"name":"Grind"}]'), 'Worker kan applicera katalogen');
update ticketing.pretix_items set role = 'ticket_vehicle' where pretix_item_id = 1;
update ticketing.pretix_items set public_listed = true;
insert into ticketing.ticket_display_settings(pretix_event_id, exempt_truck_photo, consent_text_version)
values ('30000000-0000-0000-0000-000000000021', true, '2027-1');
select ok(ticketing.pretix_apply_quotas('30000000-0000-0000-0000-000000000021', now(),
  '[{"pretix_quota_id":1,"name":"Truck","size":1000,"item_ids":[1],"available":true,"available_number":4},
    {"pretix_quota_id":2,"name":"Fredag","size":100,"variation_ids":[21],"available":false,"available_number":0},
    {"pretix_quota_id":3,"name":"Lördag","size":100,"variation_ids":[22],"available":true,"available_number":80}]'),
  'Worker kan applicera kvoterna');
reset role;

set local role anon;
select is((select count(*) from pub.ticket_products), 2::bigint, 'Dold produkt visas inte');
select is((select sale_status from pub.ticket_availability where pretix_item_id = 1), 'few_left', 'Publik status för få kvar');
select is((select remaining from pub.ticket_availability where pretix_item_id = 1), null::integer, 'Exakt antal är avstängt');
select is((select sale_status from pub.ticket_availability where pretix_item_id = 2), 'available',
  'En slutsåld variation hindrar inte köp av en annan');
select is((select variations -> 0 ->> 'sale_status' from pub.ticket_products where pretix_item_id = 2),
  'sold_out', 'Variationen visar egen kvotstatus');
select throws_ok('select * from ticketing.pretix_orders', '42501', null, 'Anon kan inte läsa ordertabellen');
select throws_ok('select * from truck.trucks', '42501', null, 'Anon kan inte läsa trucktabellen');
reset role;

set local role service_role;
select is(ticketing.integration_ingest_pretix_webhook(
  '{"organizer":"prov","event":"live","action":"pretix.event.order.paid","code":"ABC12","notification_id":1,"email":"hemligt"}') ->> 'duplicate',
  'false', 'Första leveransen sparas');
select is(ticketing.integration_ingest_pretix_webhook(
  '{"organizer":"prov","event":"live","action":"pretix.event.order.paid","code":"ABC12","notification_id":1}') ->> 'duplicate',
  'true', 'Dubblett identifieras per Pretix-event');
select is(ticketing.integration_ingest_pretix_webhook(
  '{"organizer":"prov","event":"okant","action":"pretix.event.order.paid","code":"ABC12","notification_id":1}') ->> 'ignored',
  'true', 'Okänt event köas inte');
select is(ticketing.integration_ingest_pretix_webhook(
  '{"organizer":"prov","event":"live","action":"pretix.event.order.modified","code":"ABC12"}', 1790000001) ->> 'duplicate',
  'false', 'Leverans utan notis-ID får en reservnyckel');
select is(ticketing.integration_ingest_pretix_webhook(
  '{"organizer":"prov","event":"live","action":"pretix.event.order.modified","code":"ABC12"}', 1790000001) ->> 'duplicate',
  'true', 'Omsänd signerad leverans använder samma reservnyckel');
select is((select count(*) from ticketing.integration_webhook_events where payload ? 'email'), 0::bigint,
  'Inkorgen lagrar endast godkända metadata');
select is((select count(*) from ticketing.integration_jobs where kind = 'sync_order'), 1::bigint,
  'Flera ordernotiser delar ett aktivt jobb');
create temp table ticketing_test_claim as select * from ticketing.integration_claim_jobs('worker-1', 1);
select is((select kind from ticketing_test_claim), 'sync_order', 'Kön tar körklart orderjobb först');
select ticketing.integration_ingest_pretix_webhook(
  '{"organizer":"prov","event":"live","action":"pretix.event.order.paid","code":"ABC12","notification_id":2}');
select ok((select rerun from ticketing.integration_jobs where kind = 'sync_order'), 'Notis under körning begär omkörning');
select ok((select ticketing.integration_finish_job(id, lease_token, true) from ticketing_test_claim), 'Giltig lease slutför körning');
select is((select status from ticketing.integration_jobs where kind = 'sync_order'), 'pending', 'Omkörningen ligger i kön');
truncate ticketing_test_claim;
insert into ticketing_test_claim select * from ticketing.integration_claim_jobs('worker-1', 1);
update ticketing.integration_jobs set locked_until = clock_timestamp() - interval '1 second' where kind = 'sync_order';
select ok(not (select ticketing.integration_finish_job(id, lease_token, true) from ticketing_test_claim), 'Utgången lease får inte slutföra jobbet');
create temp table ticketing_test_reclaim as select * from ticketing.integration_claim_jobs('worker-2', 1);
select is((select locked_by from ticketing_test_reclaim), 'worker-2', 'Worker tar åter en utgången lease');
select ok(not (select ticketing.integration_finish_job(id, lease_token, true) from ticketing_test_claim), 'Gammal worker kan inte kvittera ny lease');
select ok((select ticketing.integration_finish_job(id, lease_token, false, 'ratelimit', '1 minute') from ticketing_test_reclaim),
  'Rate limit skjuter upp jobb');
select is((select attempts from ticketing.integration_jobs where kind = 'sync_order'), 1, 'Rate limit förbrukar inget försök');
update ticketing.integration_jobs set run_after = clock_timestamp(), max_attempts = 2 where kind = 'sync_order';
truncate ticketing_test_reclaim;
insert into ticketing_test_reclaim select * from ticketing.integration_claim_jobs('worker-2', 1);
select ok((select ticketing.integration_finish_job(id, lease_token, false, 'api_down') from ticketing_test_reclaim),
  'Fel på sista försöket kan kvitteras');
select is((select status from ticketing.integration_jobs where kind = 'sync_order'), 'dead', 'Förbrukade försök leder till dead-letter');
select is((select count(*) from ticketing.integration_webhook_events where status = 'failed'), 3::bigint,
  'Berörda inkomna händelser markeras som misslyckade');
select is(ticketing.take_api_tokens('pretix:read', 200), 0::numeric, 'Första arbetaren får ta hela tokenbudgeten');
select ok(ticketing.take_api_tokens('pretix:read', 200) > 0, 'Tokenbudgeten ger väntetid när den är slut');
select ok(ticketing.take_api_tokens('pretix:read', 1, '30 seconds') >= 30, 'Retry-After pausar tokenbudgeten');

select ok(pg_temp.apply_order('2027-01-01', 'ABC12', ' KOPARE@example.test ', 'p', false, pg_temp.truck_positions('Scania')),
  'Ny order skapar order, position och profil');
select ok(not pg_temp.apply_order('2026-01-01', 'ABC12', 'gast@example.test', 'c', false, '[]'),
  'Äldre orderbild kan inte skriva över nya uppgifter');
select ok(not pg_temp.apply_order('2027-01-01', 'ABC12', 'kopare@example.test', 'p', false, pg_temp.truck_positions('Scania')),
  'Omkörning med samma versionsstämpel är idempotent');
select is((select count(*) from ticketing.pretix_position_answers where question_identifier = 'kostpreferens'),
  0::bigint, 'Okänt frågesvar lagras inte');
select is((select driver_name from truck.trucks), 'Föraren', 'HTML rensas ur truckfrågan');
select is((select reg_number from truck.trucks), 'ABC123', 'Registreringsnummer normaliseras');
select is((select status from truck.trucks), 'pending_approval', 'Komplett profil med samtycke går till granskning');
select ok(pg_temp.apply_order('2027-01-01', 'OTHER', 'annat@example.test', 'p', false, '[]'), 'Annan order finns');
select ok(pg_temp.apply_order('2027-01-01', 'MOCK', 'kopare@example.test', 'p', true,
  '[{"pretix_position_id":102,"positionid":1,"item_id":1,"price":0}]'), 'Testorder finns i spegeln');
select ok(pg_temp.apply_order('2027-01-01', 'UNVER', 'overifierad@example.test', 'p', false, '[]'),
  'Order för obekräftad adress finns');
select is((select count(*) from truck.trucks), 1::bigint, 'Testordern skapar ingen truck');
select ok(ticketing.pretix_apply_checkins('30000000-0000-0000-0000-000000000021', 101, '2027-01-02',
  '[{"pretix_list_id":10,"type":"entry","occurred_at":"2027-01-02T10:00:00Z"}]'), 'Check-in läses in');
select ok((select arrived_at is not null from truck.trucks), 'Check-in uppdaterar lastbilens ankomst');
select ok(ticketing.pretix_apply_checkins('30000000-0000-0000-0000-000000000021', 102, '2027-01-02',
  '[{"pretix_list_id":10,"type":"entry","occurred_at":"2027-01-02T10:00:00Z"}]'), 'Testcheck-in läses också in');
select ok(ticketing.pretix_apply_checkin_stats('30000000-0000-0000-0000-000000000021', 10, '2027-01-02',
  1, 2, 1, '[{"item_id":1,"inside_count":1,"email":"tas-bort"}]'), 'Aggregerade incheckningar lagras');
reset role;

set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"30000000-0000-0000-0000-000000000011","email":"annat@example.test","aal":"aal1"}', true);
select is((select string_agg(pretix_order_id, ',') from ticketing.pretix_orders), 'ABC12',
  'Bekräftad e-post i Auth ger enbart rätt till den egna skarpa ordern');
select is((select count(*) from truck.trucks), 1::bigint, 'Ägare med matchande e-post får läsa sin truck');
select throws_ok('update truck.trucks set status = ''approved''', '42501', null, 'Direkt statusändring är spärrad');
select throws_ok($$ select truck.update_my_truck((select id from truck.trucks), '{"status":"approved"}') $$,
  '22023', null, 'Ägarens uppdaterings-RPC avvisar statusfält');
select throws_ok($$ select truck.moderate_truck((select id from truck.trucks), 'approved') $$,
  '42501', null, 'Truckmoderator kan inte godkänna sin egen truck');

select set_config('request.jwt.claims', '{"sub":"30000000-0000-0000-0000-000000000013","email":"kopare@example.test","aal":"aal1"}', true);
select is((select count(*) from ticketing.pretix_orders), 0::bigint, 'En biljettmottagare kan inte läsa köparens order');
select is((select count(*) from ticketing.pretix_order_positions), 1::bigint, 'Mottagaren får läsa just sin position');
select is((select count(*) from truck.trucks), 0::bigint, 'Mottagaren får inte åtkomst till truckprofilen');

select set_config('request.jwt.claims', '{"sub":"30000000-0000-0000-0000-000000000014","email":"overifierad@example.test","aal":"aal1"}', true);
select is((select count(*) from ticketing.pretix_orders), 0::bigint, 'Obekräftad e-post ger ingen åtkomst');

select set_config('request.jwt.claims', '{"sub":"30000000-0000-0000-0000-000000000012","aal":"aal1"}', true);
select is((select (truck.moderate_truck((select id from truck.trucks), 'approved')).status),
  'approved', 'En annan behörig moderator kan godkänna');
reset role;
set local role anon;
select is((select count(*) from pub.trucks), 1::bigint, 'Godkänd truck med samtycke visas');
select is((select reg_number from pub.trucks), null::text, 'Registreringsnummer kräver separat samtycke');
reset role;

set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"30000000-0000-0000-0000-000000000011","aal":"aal1"}', true);
select is((select (truck.update_my_truck((select id from truck.trucks), '{"brand":"Volvo"}')).status),
  'pending_approval', 'Ägarändring kräver omgranskning');
select ok(truck.set_my_truck_consent((select id from truck.trucks), 'public_profile', false), 'Ägare återkallar samtycke');
select is((select count(*) from pub.trucks), 0::bigint, 'Återkallat samtycke döljer profilen direkt');

select set_config('request.jwt.claims', '{"sub":"30000000-0000-0000-0000-000000000016","aal":"aal1"}', true);
select is((select count(*) from ticketing.pretix_orders), 0::bigint, 'Statistikbehörighet ger inte orderåtkomst');
select is((select checkin_count from ticketing.checkin_stats_current), 1, 'Personal kan läsa aggregerat antal');
select is((select per_item -> 0 ->> 'email' from ticketing.checkin_stats_current), null::text,
  'Statistikspegeln tar bara emot aggregatfält');
select is((select sum(entries)::bigint from ticketing.checkin_timeseries(
  '30000000-0000-0000-0000-000000000021', '2027-01-02', '2027-01-03')), 1::bigint,
  'Testincheckning räknas inte i tidsserien');

select set_config('request.jwt.claims', '{"sub":"30000000-0000-0000-0000-000000000015","aal":"aal1"}', true);
select is((select count(*) from ticketing.pretix_orders), 0::bigint, 'Biljettansvarig måste använda MFA');
select set_config('request.jwt.claims', '{"sub":"30000000-0000-0000-0000-000000000015","aal":"aal2"}', true);
select is((select count(*) from ticketing.pretix_orders), 4::bigint, 'Biljettansvarig får se ordrar med MFA');
select is((select count(*) from ticketing.pretix_events), 1::bigint, 'Biljettansvarig får bara se tilldelat event');
select throws_ok($$ select ticketing.integration_request_sync('30000000-0000-0000-0000-000000000022','reconcile') $$,
  '42501', null, 'Omsynk är eventbunden');
select throws_ok($$ select ticketing.integration_ingest_pretix_webhook('{}') $$, '42501', null,
  'Inloggad biljettansvarig kan inte skriva till webhookinkorgen');
select ok(ticketing.integration_request_sync('30000000-0000-0000-0000-000000000021','reconcile') is not null,
  'Biljettansvarig kan beställa avstämning');
reset role;
select set_config('request.jwt.claims', '{}', true);

set local role service_role;
select ok(pg_temp.apply_order('2027-01-03', 'ABC12', 'kopare@example.test', 'p', false, pg_temp.truck_positions('MAN')),
  'Nyare Pretix-ändring hanteras');
select is((select brand from truck.trucks), 'Volvo', 'Lokalt ändrad uppgift skrivs inte över');
select ok((select not public_consent from truck.trucks), 'Omsynk återställer inte återkallat samtycke');
select ok(ticketing.pretix_apply_checkins('30000000-0000-0000-0000-000000000021', 101, '2027-01-04', '[]'),
  'Återställd check-in ersätter tidigare bild');
select is((select arrived_at from truck.trucks), null::timestamptz, 'Återställd check-in tar bort ankomst');
select ok(pg_temp.apply_order('2027-01-05', 'ABC12', 'kopare@example.test', 'p', false, '[]'),
  'Borttagen position kan synkas');
select ok((select missing_in_pretix from ticketing.pretix_order_positions where pretix_position_id = 101),
  'Borttagen position behåller identiteten men markeras saknad');
select is((select status from truck.trucks), 'hidden', 'Borttagen position döljer lastbilen');
select ok(ticketing.pretix_tombstone_order('30000000-0000-0000-0000-000000000021', 'ABC12', '2027-01-07'),
  'Raderad order anonymiseras');
select is((select email from ticketing.pretix_orders where pretix_order_id = 'ABC12'), null::text,
  'Tombstone tar bort e-post');
select ok(not pg_temp.apply_order('2027-01-06', 'ABC12', 'kopare@example.test', 'p', false, pg_temp.truck_positions('Scania')),
  'Köad snapshot kan inte återställa raderade uppgifter');
select is((select description from truck.trucks), null::text, 'Anonymiserad truck saknar profiltext');
select ok(ticketing.pretix_tombstone_order('30000000-0000-0000-0000-000000000021', 'UNKNOWN', '2027-01-07'),
  '404 markeras även om ordern aldrig hann läsas in');
select ok(not pg_temp.apply_order('2027-01-06', 'UNKNOWN', 'kopare@example.test', 'p', false, '[]'),
  'En gammal snapshot kan inte skapa en redan raderad order');
reset role;

set local role service_role;
update ticketing.ticket_display_settings set show_exact_remaining = true;
select is((select remaining from pub.ticket_availability where pretix_item_id = 1), 4, 'Exakt antal kan aktiveras');
update ticketing.pretix_quotas set availability_synced_at = now() - interval '3 minutes';
select is((select sale_status from pub.ticket_availability where pretix_item_id = 1), 'unknown', 'Gammal kvot visas neutralt');
select is((select remaining from pub.ticket_availability where pretix_item_id = 1), null::integer, 'Gammalt antal visas aldrig');
select ok(ticketing.integration_schedule_jobs(now()) > 0, 'Schemaläggaren köar periodiska jobb');
select is(ticketing.integration_schedule_jobs(now()), 0, 'Samma tidslucka köas en gång');

create temp table ticketing_test_dead as select id from ticketing.integration_jobs
where kind = 'sync_order' and status = 'dead';
grant select on ticketing_test_dead to authenticated;
select ok((select count(*) > 0 from ticketing.integration_health_alerts() where key = 'jobs.dead'),
  'Dead-letter öppnar ett larm');
update ticketing.integration_alerts set last_sent_at = now() where key = 'jobs.dead';
select is((select count(*) from ticketing.integration_health_alerts() where key = 'jobs.dead'), 0::bigint,
  'Levererat larm skickas inte på nytt');

insert into ticketing.ticket_grant_limits(pretix_event_id, counterpart_type, counterpart_id, included_tickets)
values ('30000000-0000-0000-0000-000000000021', 'sponsor_agreement', '30000000-0000-0000-0000-000000000031', 2);
insert into ticketing.ticket_grants
  (id, pretix_event_id, kind, counterpart_type, counterpart_id, pretix_item_id, quantity, method,
    idempotency_key, requested_by, status)
values
  ('30000000-0000-0000-0000-000000000041', '30000000-0000-0000-0000-000000000021', 'sponsor',
   'sponsor_agreement', '30000000-0000-0000-0000-000000000031', 2, 2, 'voucher',
   'sponsor:prov:1', '30000000-0000-0000-0000-000000000011', 'requested'),
  ('30000000-0000-0000-0000-000000000042', '30000000-0000-0000-0000-000000000021', 'sponsor',
   'sponsor_agreement', '30000000-0000-0000-0000-000000000031', 2, 1, 'voucher',
   'sponsor:prov:2', '30000000-0000-0000-0000-000000000011', 'requested');
reset role;

set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"30000000-0000-0000-0000-000000000015","aal":"aal2"}', true);
select ok(ticketing.integration_requeue_dead((select id from ticketing_test_dead)) is not null,
  'Behörig kan köa om ett dead-letter-jobb');
select is((select dead_jobs from ticketing.get_integration_health('30000000-0000-0000-0000-000000000021')),
  0::bigint, 'Ersatt dead-letter räknas inte som ett öppet fel');
select is(ticketing.approve_ticket_grant('30000000-0000-0000-0000-000000000041'),
  '30000000-0000-0000-0000-000000000041'::uuid, 'En annan behörig användare godkänner tilldelningen');
select throws_ok($$ select ticketing.approve_ticket_grant('30000000-0000-0000-0000-000000000042') $$,
  '23514', null, 'Biljetttaket stoppar ytterligare godkännande');
select throws_ok('update ticketing.ticket_grant_limits set included_tickets = 1',
  '23514', null, 'Biljetttaket kan inte sänkas under godkänd tilldelning');
select is(ticketing.approve_ticket_grant('30000000-0000-0000-0000-000000000042', 'Extra för arrangören'),
  '30000000-0000-0000-0000-000000000042'::uuid, 'Motiverat undantag kan godkännas');
select throws_ok($$
  select ticketing.approve_ticket_grant(ticketing.request_ticket_grant(
    '30000000-0000-0000-0000-000000000021', 'sponsor', 'sponsor_agreement',
    '30000000-0000-0000-0000-000000000031', 2, 1, 'voucher', 'sponsor:prov:3'))
$$, '42501', null, 'Biljettansvarig får inte godkänna sin egen tilldelning');
reset role;
select set_config('request.jwt.claims', '{}', true);

delete from core.role_permissions
where permission_key = 'ticketing.read' and role_id = (select id from core.roles where key = 'ticket_admin');
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"30000000-0000-0000-0000-000000000015","aal":"aal2"}', true);
select is((select count(*) from ticketing.ticket_grants), 0::bigint,
  'En roll med enbart skrivbehörighet ser inga tilldelningar');
select throws_ok('update ticketing.ticket_grant_limits set included_tickets = 1',
  '23514', null, 'Biljetttaket räknar även tilldelningar som skrivarens RLS döljer');
reset role;
select set_config('request.jwt.claims', '{}', true);

set local role service_role;
select is((select count(*) from ticketing.integration_health_alerts() where key = 'jobs.dead'), 0::bigint,
  'Åtgärdat larm skickas inte längre');
select ok((select resolved_at is not null from ticketing.integration_alerts where key = 'jobs.dead'),
  'Hälsokollen stänger larm efter omköning');
reset role;

set local role service_role;
select ok(pg_temp.apply_order('2027-01-08', 'OWNGDPR', 'kopare@example.test', 'p', false,
  jsonb_set(pg_temp.truck_positions('Scania'), '{0,pretix_position_id}', '103')),
  'Separat fordonsorder finns för ägarens anonymisering');
reset role;
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"30000000-0000-0000-0000-000000000011","aal":"aal1"}', true);
select lives_ok($$ select truck.anonymize_my_truck((select id from truck.trucks where anonymized_at is null)) $$,
  'Ägare kan anonymisera sin profil');
reset role;
select set_config('request.jwt.claims', '{}', true);

set local role service_role;
select ok(pg_temp.apply_order('2027-01-09', 'OWNGDPR', 'kopare@example.test', 'p', false,
  jsonb_set(pg_temp.truck_positions('Volvo'), '{0,pretix_position_id}', '103')),
  'Biljettfakta uppdateras efter profilens anonymisering');
select is((select attendee_email from ticketing.pretix_order_positions where pretix_position_id = 103),
  null::text, 'Omsynk återställer inte positionens personfält');
select is((select count(*) from ticketing.pretix_position_answers a join ticketing.pretix_order_positions pos
  on pos.id = a.position_id where pos.pretix_position_id = 103), 0::bigint,
  'Omsynk återställer inte den anonymiserade profilens frågesvar');
reset role;

update core.events set starts_at = now() - interval '3 days', ends_at = now() - interval '2 days'
  where id = '30000000-0000-0000-0000-000000000001';
set local role service_role;
select ok(ticketing.pretix_purge_pii('30000000-0000-0000-0000-000000000021', now() - interval '1 day') > 0,
  'Gallring anonymiserar ordrar efter eventet');
select is((select count(email) from ticketing.pretix_orders), 0::bigint, 'Gallring tar bort köparnas e-post');
select ok(pg_temp.apply_order('2027-01-10', 'LATE', 'kopare@example.test', 'p', false,
  jsonb_set(pg_temp.truck_positions('Scania'), '{0,pretix_position_id}', '104')),
  'Sen backfill kan bevara ekonomiska fakta efter gallring');
select ok((select email is null and anonymized_at is not null from ticketing.pretix_orders where pretix_order_id = 'LATE'),
  'Sen backfill sparar inga nya personuppgifter för gallrat event');
reset role;

select * from finish();
rollback;
