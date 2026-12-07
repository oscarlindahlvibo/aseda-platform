begin;
create extension if not exists pgtap with schema extensions;
set local search_path = extensions, public;

select plan(76);

create function pg_temp.staff_id(p_id integer)
returns uuid language sql immutable as $$
  select ('20000000-0000-0000-0000-' || lpad(p_id::text, 12, '0'))::uuid;
$$;
create function pg_temp.staff_jwt(p_id integer, p_aal text default 'aal1')
returns void language sql as $$
  select set_config('request.jwt.claims', jsonb_build_object(
    'sub', pg_temp.staff_id(p_id), 'role', 'authenticated', 'aal', p_aal
  )::text, true);
$$;

insert into auth.users (id, email, raw_app_meta_data, raw_user_meta_data)
select pg_temp.staff_id(n), 'staff-' || n || '@test.invalid',
       jsonb_build_object('kind', case when n = 5 then 'admin' else 'staff' end), '{}'
from generate_series(1, 5) n;

insert into core.events (id, slug, year, name, starts_at, ends_at, stage) values
  (pg_temp.staff_id(11), 'staff-test', 2027, 'Bemanning', now() - interval '1 day', now() + interval '4 days', 'announced'),
  (pg_temp.staff_id(12), 'staff-annat', 2028, 'Annat event', now(), now() + interval '5 days', 'draft');

insert into core.role_assignments (profile_id, role_id, event_id)
select pg_temp.staff_id(v.uid), r.id, pg_temp.staff_id(11)
from (values (1, 'staff_member'), (2, 'staff_member'), (3, 'staff_manager'),
             (4, 'ledger_operator'), (5, 'event_admin')) as v(uid, role_key)
join core.roles r on r.key = v.role_key;

insert into staff.teams (id, event_id, code, name) values
  (pg_temp.staff_id(21), pg_temp.staff_id(11), 'bar', 'Bar'),
  (pg_temp.staff_id(22), pg_temp.staff_id(12), 'bar', 'Annan bar');

insert into staff.work_sites (id, event_id, name, address, requires_ledger)
values (pg_temp.staff_id(31), pg_temp.staff_id(11), 'Östra baren', 'Testgatan 1', true);

insert into staff.staff_positions (id, event_id, team_id, name, min_age)
values (pg_temp.staff_id(41), pg_temp.staff_id(11), pg_temp.staff_id(21), 'Barpersonal', 18);

insert into staff.staff_members (id, event_id, user_id, full_name, birth_date, status) values
  (pg_temp.staff_id(51), pg_temp.staff_id(11), pg_temp.staff_id(1), 'Funktionär A', '2000-01-01', 'accepted'),
  (pg_temp.staff_id(52), pg_temp.staff_id(11), pg_temp.staff_id(2), 'Funktionär B', '2001-01-01', 'accepted'),
  (pg_temp.staff_id(53), pg_temp.staff_id(11), null, 'Importerad', '2020-01-01', 'accepted'),
  (pg_temp.staff_id(54), pg_temp.staff_id(12), null, 'Annat event', null, 'applied');

insert into staff.schedule_settings (event_id, availability_deadline, ledger_retain_until)
values (pg_temp.staff_id(11), now() - interval '1 minute', current_date + 730);

insert into staff.availability_blocks (id, event_id, label, starts_at, ends_at) values
  (pg_temp.staff_id(61), pg_temp.staff_id(11), 'Första blocket', now() - interval '3 hours', now()),
  (pg_temp.staff_id(62), pg_temp.staff_id(11), 'Andra blocket', now(), now() + interval '3 hours'),
  (pg_temp.staff_id(63), pg_temp.staff_id(12), 'Annat event', now(), now() + interval '3 hours');

insert into staff.availability_windows (id, event_id, staff_id, block_id, starts_at, ends_at, level) values
  (pg_temp.staff_id(71), pg_temp.staff_id(11), pg_temp.staff_id(51), pg_temp.staff_id(61), null, null, 'preferred'),
  (pg_temp.staff_id(72), pg_temp.staff_id(11), pg_temp.staff_id(51), pg_temp.staff_id(62), null, null, 'available'),
  (pg_temp.staff_id(73), pg_temp.staff_id(11), pg_temp.staff_id(52), null, now() - interval '3 hours', now() + interval '3 hours', 'available'),
  (pg_temp.staff_id(74), pg_temp.staff_id(11), pg_temp.staff_id(51), null, now() + interval '10 hours', now() + interval '30 hours', 'available');

insert into staff.shifts (id, event_id, position_id, site_id, starts_at, ends_at, target_count) values
  (pg_temp.staff_id(81), pg_temp.staff_id(11), pg_temp.staff_id(41), pg_temp.staff_id(31), now() - interval '1 hour', now() + interval '1 hour', 2),
  (pg_temp.staff_id(82), pg_temp.staff_id(11), pg_temp.staff_id(41), pg_temp.staff_id(31), now(), now() + interval '2 hours', 1),
  (pg_temp.staff_id(83), pg_temp.staff_id(11), pg_temp.staff_id(41), pg_temp.staff_id(31), now() + interval '10 hours', now() + interval '11 hours', 1),
  (pg_temp.staff_id(84), pg_temp.staff_id(11), pg_temp.staff_id(41), pg_temp.staff_id(31), now() + interval '12 hours', now() + interval '14 hours', 1),
  (pg_temp.staff_id(85), pg_temp.staff_id(11), pg_temp.staff_id(41), pg_temp.staff_id(31), now() + interval '3 days', now() + interval '73 hours', 1);

select is((select count(*)::int from pg_class c join pg_namespace n on n.oid = c.relnamespace
  where n.nspname = 'staff' and c.relkind = 'r' and not c.relrowsecurity), 0,
  'Alla bastabeller i staff använder RLS');
select is((select count(*)::int from pg_class c join pg_namespace n on n.oid = c.relnamespace
  where n.nspname = 'staff' and c.relkind in ('r', 'v')
    and (has_table_privilege('anon', c.oid, 'SELECT, INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER')
      or has_any_column_privilege('anon', c.oid, 'SELECT, INSERT, UPDATE, REFERENCES'))),
  0, 'Anon har inga grants i staff');

set local role anon;
select throws_ok($$ select * from staff.my_schedule $$, '42501', null, 'Anon kan inte läsa Mitt schema');
select throws_ok($$ select * from staff.attendance_events $$, '42501', null, 'Anon kan inte läsa personalliggaren');
reset role;

set local role authenticated;
select pg_temp.staff_jwt(3);
select is((select count(*)::int from staff.staff_members), 3, 'Bemanningsansvarig ser profiler i sitt event');
select is((select count(*)::int from staff.availability_windows), 4, 'Bemanningsansvarig ser samtliga tillgänglighetssvar i sitt event');
select throws_ok($$
  insert into staff.staff_positions (event_id, team_id, name)
  values (pg_temp.staff_id(11), pg_temp.staff_id(22), 'Fel event')
$$, '23503', null, 'Position kan bara kopplas till lag i samma event');
select is(staff.validate_assignment(pg_temp.staff_id(51), pg_temp.staff_id(81)) -> 'hard',
  '[]'::jsonb, 'Två angränsande block täcker hela passet');
select ok((staff.validate_assignment(pg_temp.staff_id(53), pg_temp.staff_id(81)) -> 'hard') ? 'H_AGE',
  'Positionens åldersgräns kontrolleras');
select ok((staff.validate_assignment(pg_temp.staff_id(51), pg_temp.staff_id(85)) -> 'hard') ? 'H_AVAIL',
  'Obesvarad tid efter deadline blockerar');

select throws_ok($$
  insert into staff.shift_assignments (event_id, shift_id, staff_id) values
    (pg_temp.staff_id(11), pg_temp.staff_id(81), pg_temp.staff_id(51)),
    (pg_temp.staff_id(11), pg_temp.staff_id(82), pg_temp.staff_id(51))
$$, '23514', null, 'Överlapp spärras även när båda tilldelningarna skrivs samtidigt i en sats');

insert into staff.shift_assignments (id, event_id, shift_id, staff_id) values
  (pg_temp.staff_id(91), pg_temp.staff_id(11), pg_temp.staff_id(81), pg_temp.staff_id(51)),
  (pg_temp.staff_id(92), pg_temp.staff_id(11), pg_temp.staff_id(81), pg_temp.staff_id(52)),
  (pg_temp.staff_id(94), pg_temp.staff_id(11), pg_temp.staff_id(84), pg_temp.staff_id(51));

select ok((staff.validate_assignment(pg_temp.staff_id(51), pg_temp.staff_id(82)) -> 'hard') ? 'H_OVERLAP',
  'Överlappande primärpass ger H_OVERLAP');
select ok((staff.validate_assignment(pg_temp.staff_id(51), pg_temp.staff_id(83)) -> 'hard') ? 'H_REST',
  'Vila under elva timmar ger H_REST');
select is(staff.validate_assignment(pg_temp.staff_id(51), pg_temp.staff_id(84)) -> 'hard',
  '[]'::jsonb, 'Exakt elva timmars vila är tillåtet');
select throws_ok($$
  insert into staff.shift_assignments (event_id, shift_id, staff_id, override_reason)
  values (pg_temp.staff_id(11), pg_temp.staff_id(82), pg_temp.staff_id(51), 'Manuellt')
$$, '23514', null, 'Överlapp spärras även vid direkt skrivning med motivering');

select pg_temp.staff_jwt(1);
select is((select count(*)::int from staff.availability_windows), 3, 'A ser alla egna tillgänglighetssvar');
select is((select count(*)::int from staff.availability_windows where staff_id = pg_temp.staff_id(52)),
  0, 'A kan inte läsa B:s tillgänglighet');
select is((select count(*)::int from staff.availability_blocks), 2, 'A ser bara tillgänglighetsblock för sitt event');
select is((select count(*)::int from staff.staff_members), 0, 'A ser inga administrativa profilrader');
select is((select count(*)::int from staff.shift_assignments), 0, 'A ser inga arbetskopior');
select is((select count(*)::int from staff.my_schedule), 0, 'A ser inga pass före publicering');
select throws_ok($$ select staff.publish_schedule(pg_temp.staff_id(11)) $$,
  '42501', null, 'A kan inte publicera schema');
select throws_ok($$ select staff.validate_assignment(pg_temp.staff_id(52), pg_temp.staff_id(81)) $$,
  '42501', null, 'A kan inte använda validering för att läsa av B:s tillgänglighet');
select throws_ok($$
  insert into staff.availability_windows (event_id, staff_id, block_id, level)
  values (pg_temp.staff_id(11), pg_temp.staff_id(52), pg_temp.staff_id(61), 'available')
$$, '42501', null, 'A kan inte lägga in ett tillgänglighetssvar åt B');
with changed as (
  update staff.availability_windows set level = 'unavailable' where id = pg_temp.staff_id(73) returning id
)
select is((select count(*)::int from changed), 0, 'A kan inte ändra B:s tillgänglighet');
select throws_ok($$
  update staff.availability_windows set staff_id = pg_temp.staff_id(52) where id = pg_temp.staff_id(71)
$$, '42501', null, 'A kan inte flytta sitt eget svar till B');
select lives_ok($$
  insert into staff.availability_windows (id, event_id, staff_id, starts_at, ends_at, level, late)
  values (pg_temp.staff_id(75), pg_temp.staff_id(11), pg_temp.staff_id(51),
          now(), now() + interval '10 minutes', 'unavailable', false)
$$, 'A kan spara ett eget fritt intervall');
select ok((select late from staff.availability_windows where id = pg_temp.staff_id(75)),
  'Databasen markerar ett sent svar');

select pg_temp.staff_jwt(3);
select ok((staff.validate_assignment(pg_temp.staff_id(51), pg_temp.staff_id(81)) -> 'hard') ? 'H_AVAIL',
  'Ett nekande intervall blockerar även vid annan full täckning');
select throws_ok($$ select staff.publish_schedule(pg_temp.staff_id(11)) $$,
  '23514', null, 'Publicering validerar på nytt efter ändrad tillgänglighet');
select throws_ok($$ select staff.publish_schedule(pg_temp.staff_id(12)) $$,
  '42501', null, 'Bemanningsansvarig kan inte publicera andra event');

select pg_temp.staff_jwt(1);
select lives_ok($$ delete from staff.availability_windows where id = pg_temp.staff_id(75) $$,
  'A kan ta bort ett eget tillgänglighetssvar');

select pg_temp.staff_jwt(3);
select throws_ok($$ select staff.publish_schedule(pg_temp.staff_id(11)) $$,
  '23514', 'Schemat innehåller pass under minimibemanningen (H_MINCOUNT)',
  'Publicering kräver beslut för underbemannade pass');
update staff.shifts set min_count = 0 where id in (pg_temp.staff_id(82), pg_temp.staff_id(83), pg_temp.staff_id(85));

insert into staff.skills (id, event_id, code, name)
values (pg_temp.staff_id(101), pg_temp.staff_id(11), 'hlr', 'HLR');
insert into staff.shift_skill_requirements (event_id, shift_id, skill_id)
values (pg_temp.staff_id(11), pg_temp.staff_id(81), pg_temp.staff_id(101));
insert into staff.staff_skills (event_id, staff_id, skill_id)
values (pg_temp.staff_id(11), pg_temp.staff_id(52), pg_temp.staff_id(101));
select throws_ok($$ select staff.publish_schedule(pg_temp.staff_id(11)) $$,
  '23514', 'Schemat saknar obligatorisk kompetens (H_SKILL)', 'Självdeklarerad kompetens räcker inte som standard');
update staff.staff_skills set status = 'verified' where staff_id = pg_temp.staff_id(52);
select is(staff.publish_schedule(pg_temp.staff_id(11)), 1, 'Verifierad kompetens möjliggör publicering');
select is((select count(*)::int from staff.published_assignments), 3, 'Bemanningsansvarig ser båda funktionärernas publicerade tilldelningar');

select pg_temp.staff_jwt(1);
select is((select count(*)::int from staff.my_schedule), 2, 'A ser sina egna publicerade pass');
select is((select count(*)::int from staff.published_assignments where staff_id = pg_temp.staff_id(52)),
  0, 'A kan inte läsa B:s publicerade pass direkt');
select is((select count(*)::int from staff.my_schedule where assignment_id = pg_temp.staff_id(92)),
  0, 'B:s pass finns inte i A:s Mitt schema');
select is((select position_name from staff.my_schedule where assignment_id = pg_temp.staff_id(91)),
  'Barpersonal', 'Mitt schema innehåller positionen från publiceringen');
select throws_ok($$ select staff.confirm_assignment(pg_temp.staff_id(11), 1, pg_temp.staff_id(92)) $$,
  '42501', null, 'A kan inte bekräfta B:s pass');
select lives_ok($$ select staff.confirm_assignment(pg_temp.staff_id(11), 1, pg_temp.staff_id(91)) $$,
  'A kan bekräfta sitt eget publicerade pass');
select is(staff.confirm_assignment(pg_temp.staff_id(11), 1, pg_temp.staff_id(91)),
  (select confirmed_at from staff.my_schedule where assignment_id = pg_temp.staff_id(91)),
  'Upprepad bekräftelse returnerar den ursprungliga tiden som visas i Mitt schema');
select throws_ok($$ select * from staff.ledger_entries $$, '42501', null,
  'Grundmigrationens provisoriska liggare är stängd för klienter');
select pg_temp.staff_jwt(2);
select is((select count(*)::int from staff.my_schedule), 1, 'B ser bara sitt eget publicerade pass');

select pg_temp.staff_jwt(3);
delete from staff.shift_assignments where id = pg_temp.staff_id(94);
update staff.shifts set understaffed_reason = 'Passet får fyllas efter publicering' where id = pg_temp.staff_id(84);
update staff.staff_positions set name = 'Barvärd' where id = pg_temp.staff_id(41);
select pg_temp.staff_jwt(1);
select is((select count(*)::int from staff.my_schedule), 2, 'Borttagning ur utkast ändrar inte publiceringen');
select is((select position_name from staff.my_schedule where assignment_id = pg_temp.staff_id(91)),
  'Barpersonal', 'Redigering av position ändrar inte den publicerade snapshoten');

select throws_ok($$
  select staff.record_attendance(pg_temp.staff_id(110), pg_temp.staff_id(11), pg_temp.staff_id(52), pg_temp.staff_id(31), 'in')
$$, '42501', null, 'A kan inte stämpla in B');
select throws_ok($$
  select staff.record_attendance(pg_temp.staff_id(110), pg_temp.staff_id(11), pg_temp.staff_id(51), pg_temp.staff_id(31), 'out')
$$, '23514', null, 'Utstämpling kräver en öppen instämpling');
select is(staff.record_attendance(pg_temp.staff_id(111), pg_temp.staff_id(11), pg_temp.staff_id(51), pg_temp.staff_id(31), 'in'),
  pg_temp.staff_id(111), 'A kan stämpla in på sitt pågående publicerade pass');
select is(staff.record_attendance(pg_temp.staff_id(111), pg_temp.staff_id(11), pg_temp.staff_id(51), pg_temp.staff_id(31), 'in'),
  pg_temp.staff_id(111), 'Samma förfrågan kan spelas om');
select throws_ok($$
  select staff.record_attendance(pg_temp.staff_id(112), pg_temp.staff_id(11), pg_temp.staff_id(51), pg_temp.staff_id(31), 'in')
$$, '23514', null, 'Dubbel instämpling spärras');
select is((select count(*)::int from staff.attendance_events), 0, 'A saknar läsåtkomst till hela liggaren, även egna rader');
select throws_ok($$
  insert into staff.attendance_events (id, event_id) values (pg_temp.staff_id(113), pg_temp.staff_id(11))
$$, '42501', null, 'A kan inte skriva direkt till liggaren');

select pg_temp.staff_jwt(5, 'aal2');
select throws_ok($$ select staff.archive_ledger(pg_temp.staff_id(11)) $$,
  '23514', null, 'Liggaren kan inte arkiveras med öppna instämplingar');
select pg_temp.staff_jwt(1);
select is(staff.record_attendance(pg_temp.staff_id(112), pg_temp.staff_id(11), pg_temp.staff_id(51), pg_temp.staff_id(31), 'out'),
  pg_temp.staff_id(112), 'A kan stämpla ut från rätt plats');

select pg_temp.staff_jwt(4);
select is((select count(*)::int from staff.attendance_events), 2, 'In- och utstämpling sparas som två händelser för liggaroperatören');
select is((select min(retain_until) from staff.attendance_events), current_date + 730, 'Gallringsdatum följer med händelserna');
select is((select count(*)::int from staff.staff_members), 0, 'Liggaroperatören ser inte bemanningens administrativa profiler');
select throws_ok($$ select staff.archive_ledger(pg_temp.staff_id(11)) $$,
  '42501', null, 'Liggaroperatören kan inte arkivera liggaren');

select pg_temp.staff_jwt(5, 'aal2');
select lives_ok($$ select staff.archive_ledger(pg_temp.staff_id(11)) $$, 'Eventadmin kan spärra liggaren för arkivering');
select is((select count(*)::int from staff.attendance_events), 2, 'Separat arkivbehörighet ger tillgång till arkiverade händelser');
select pg_temp.staff_jwt(4);
select is((select count(*)::int from staff.attendance_events), 0, 'Spärrad liggare döljs för liggaroperatören');
select throws_ok($$
  select staff.record_attendance(pg_temp.staff_id(113), pg_temp.staff_id(11), pg_temp.staff_id(52), pg_temp.staff_id(31), 'in')
$$, '55000', null, 'Spärrad liggare tar inte emot nya stämplingar');

select pg_temp.staff_jwt(3);
select is(staff.publish_schedule(pg_temp.staff_id(11)), 2, 'Ny publicering skapar nästa version');
select is((select count(*)::int from staff.published_assignments where version = 1), 3, 'Administratören behåller tidigare publicering');
select pg_temp.staff_jwt(1);
select is((select count(*)::int from staff.my_schedule), 1, 'Mitt schema följer endast senaste versionen');
select is((select count(*)::int from staff.published_assignments where version = 1), 0, 'A kan inte läsa ersatta versioner direkt');
select is((select position_name from staff.my_schedule), 'Barvärd', 'Den senaste publiceringen visar den nya positionen');
select ok((select confirmed_at is null from staff.my_schedule), 'En ny version kräver ny bekräftelse');
select throws_ok($$ select staff.confirm_assignment(pg_temp.staff_id(11), 1, pg_temp.staff_id(91)) $$,
  '42501', null, 'A kan inte bekräfta en ersatt version');
reset role;

select throws_ok($$ update staff.attendance_events set kind = 'in' where id = pg_temp.staff_id(112) $$,
  '55000', null, 'Liggaren stoppar ändring även som databasägare');
select throws_ok($$ delete from staff.attendance_events where id = pg_temp.staff_id(111) $$,
  '55000', null, 'Liggaren stoppar borttagning även som databasägare');
select throws_ok($$ truncate staff.attendance_events $$,
  '55000', null, 'Liggaren stoppar TRUNCATE');

update core.profiles set active = false where id = pg_temp.staff_id(1);
set local role authenticated;
select pg_temp.staff_jwt(1);
select is((select count(*)::int from staff.my_schedule), 0, 'Ett inaktiverat konto ser inget schema');
select is((select count(*)::int from staff.availability_windows), 0, 'Ett inaktiverat konto ser ingen tillgänglighet');
reset role;

select * from finish();
rollback;
