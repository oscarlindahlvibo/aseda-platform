begin;
create extension if not exists pgtap with schema extensions;
set local search_path = extensions, public;

select plan(35);

create function pg_temp.fixture(n integer) returns uuid language sql immutable as $$
  select ('40000000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid
$$;
create function pg_temp.login(n integer, aal text default 'aal2') returns void language sql as $$
  select set_config('request.jwt.claims',
    jsonb_build_object('sub', pg_temp.fixture(n), 'role', 'authenticated', 'aal', aal)::text, true);
$$;

insert into auth.users (id, email, raw_app_meta_data)
select pg_temp.fixture(n), n || '@event.test.invalid', '{"kind":"admin"}'
from generate_series(1, 4) as n;
insert into core.events (id, slug, year, name, starts_at, ends_at, stage) values
  (pg_temp.fixture(11), 'planering', 2060, 'Planering', now(), now() + interval '1 day', 'announced'),
  (pg_temp.fixture(12), 'planering-dold', 2061, 'Dold', now(), now() + interval '1 day', 'draft');

insert into core.roles (key, name) values ('test_budget_reader', 'Ekonomiläsare');
insert into core.role_permissions (role_id, permission_key)
select id, 'budget.read' from core.roles where key = 'test_budget_reader';
insert into core.role_assignments (profile_id, role_id, event_id)
select pg_temp.fixture(a.n), r.id, pg_temp.fixture(11)
from (values (1, 'planner'), (2, 'event_admin'), (3, 'test_budget_reader')) a(n, role_key)
join core.roles r on r.key = a.role_key;

insert into event.milestones (id, event_id, title, target_date)
values (pg_temp.fixture(20), pg_temp.fixture(12), 'Intern milstolpe', current_date);
insert into event.program_slots (event_id, title, starts_at, ends_at, status)
values (pg_temp.fixture(12), 'Dolt event', '2061-05-01 11:00+02', '2061-05-01 12:00+02', 'published');

select pg_temp.login(1, 'aal1');
set local role authenticated;

select lives_ok($$insert into event.tasks (id, event_id, title, owner_id, due_date)
  values (pg_temp.fixture(21), pg_temp.fixture(11), 'Beställ staket', pg_temp.fixture(1), current_date),
         (pg_temp.fixture(22), pg_temp.fixture(11), 'Sätt ut staket', null, current_date),
         (pg_temp.fixture(23), pg_temp.fixture(11), 'Kontrollera staket', null, current_date)$$,
  'Planeraren kan lägga upp uppgifter, ansvarig och deadline');
select throws_ok($$insert into event.tasks (event_id, title) values (pg_temp.fixture(12), 'Fel event')$$,
  '42501', null, 'Planeraren kan inte skapa uppgifter i ett annat event');
select throws_ok($$update event.tasks set milestone_id = pg_temp.fixture(20) where id = pg_temp.fixture(21)$$,
  '23503', null, 'En milstolpe måste tillhöra samma event');
select lives_ok($$insert into event.task_assignees (event_id, task_id, user_id)
  values (pg_temp.fixture(11), pg_temp.fixture(21), pg_temp.fixture(4))$$,
  'En uppgift kan ha medhjälpare');
select lives_ok($$insert into event.task_dependencies (event_id, task_id, depends_on_id) values
  (pg_temp.fixture(11), pg_temp.fixture(23), pg_temp.fixture(22)),
  (pg_temp.fixture(11), pg_temp.fixture(22), pg_temp.fixture(21))$$,
  'Flera uppgiftsberoenden kan sparas tillsammans');
select throws_ok($$insert into event.task_dependencies (event_id, task_id, depends_on_id)
  values (pg_temp.fixture(11), pg_temp.fixture(21), pg_temp.fixture(23))$$,
  '23514', null, 'En indirekt cykel stoppas');
select throws_ok($$insert into event.task_dependencies (event_id, task_id, depends_on_id) values
  (pg_temp.fixture(11), pg_temp.fixture(21), pg_temp.fixture(22)),
  (pg_temp.fixture(11), pg_temp.fixture(22), pg_temp.fixture(23))$$,
  '23514', null, 'En flerradsinsättning kan inte skapa en cykel');

insert into event.checklists (id, event_id, task_id, title)
values (pg_temp.fixture(24), pg_temp.fixture(11), pg_temp.fixture(21), 'Inköp');
insert into event.checklist_items (id, event_id, checklist_id, label, requires_note, assignee_id, due_at)
values (pg_temp.fixture(25), pg_temp.fixture(11), pg_temp.fixture(24), 'Kontrollera mängd', true, pg_temp.fixture(1), now());
select throws_ok($$update event.checklist_items set done = true$$,
  '23514', null, 'En punkt med anteckningskrav kan inte slutföras utan anteckning');
update event.checklist_items set done = true, note = 'Fem staket', done_by = pg_temp.fixture(4);
select is((select done_by from event.checklist_items), pg_temp.fixture(1), 'Systemet stämplar den som faktiskt bockade av');
update event.checklist_items set done = false;
select ok((select done_at is null and done_by is null from event.checklist_items),
  'Ångrad avbockning rensar tid och användare');

insert into event.stages (event_id, name, min_changeover_minutes) values
  (pg_temp.fixture(11), 'Stora scenen', 15), (pg_temp.fixture(11), 'Lilla scenen', 0);
insert into event.artists (id, event_id, name) values (pg_temp.fixture(26), pg_temp.fixture(11), 'Artisten');
insert into event.bookings (event_id, artist_id, status)
values (pg_temp.fixture(11), pg_temp.fixture(26), 'confirmed');

insert into event.program_slots (id, event_id, stage_id, booking_id, title, starts_at, ends_at, internal_note)
select pg_temp.fixture(27), pg_temp.fixture(11), s.id, b.id, 'Konsert', '2060-05-01 12:00+02', '2060-05-01 13:00+02', 'Intern'
from event.stages s cross join event.bookings b where s.name = 'Stora scenen';
select throws_ok($$insert into event.program_slots (event_id, stage_id, title, starts_at, ends_at)
  select event_id, id, 'Krock', '2060-05-01 12:30+02', '2060-05-01 13:30+02'
  from event.stages where name = 'Stora scenen'$$, '23P01', null, 'Scenkrock nekas av databasen');
select throws_ok($$insert into event.program_slots (event_id, stage_id, booking_id, title, starts_at, ends_at)
  select s.event_id, s.id, b.id, 'Dubbelbokning', '2060-05-01 12:30+02', '2060-05-01 13:30+02'
  from event.stages s cross join event.bookings b where s.name = 'Lilla scenen'$$,
  '23P01', null, 'Samma artist kan inte dubbelbokas på olika scener');
select lives_ok($$insert into event.program_slots (event_id, stage_id, title, starts_at, ends_at)
  select event_id, id, 'Direkt efter', '2060-05-01 13:00+02', '2060-05-01 13:30+02'
  from event.stages where name = 'Stora scenen'$$, 'Pass kan ligga direkt efter varandra');
select is((select count(*)::integer from event.v_program_conflicts), 1, 'Kort ombyggnadstid visas som en varning');
select throws_ok($$update event.program_slots set status = 'published' where id = pg_temp.fixture(27)$$,
  '42501', null, 'Programredigeraren saknar rätt att publicera');

insert into event.site_maps (id, event_id, name, slug)
values (pg_temp.fixture(30), pg_temp.fixture(11), 'Området', 'omradet');
insert into event.site_features (event_id, map_id, name, kind, geometry, internal_note) values
  (pg_temp.fixture(11), pg_temp.fixture(30), 'Entré', 'place', '{"type":"Point","coordinates":[15.34,57.17]}', 'Internt'),
  (pg_temp.fixture(11), pg_temp.fixture(30), 'Lastzon', 'place', '{"type":"Point","coordinates":[15.35,57.17]}', null);
update event.site_features set layer = 'production' where name = 'Lastzon';
select throws_ok($$update event.site_features set geometry = '{"type":"Point","coordinates":[15.34,"internt"]}'
  where name = 'Entré'$$, '23514', null, 'Geometrin kan inte innehålla fritext i koordinaterna');
select throws_ok($$update event.site_maps set status = 'published'$$, '42501', null,
  'Kartredigering ger ingen publiceringsrätt');
reset role;

select pg_temp.login(2);
set local role authenticated;
update event.stages set status = 'published' where name = 'Stora scenen';
update event.program_slots set status = 'published' where id = pg_temp.fixture(27);
update event.site_maps set status = 'published';
update event.site_features set status = 'published' where name = 'Entré';
select throws_ok($$update event.site_features set status = 'published' where name = 'Lastzon'$$,
  '23514', null, 'Produktionslagret kan inte publiceras');

insert into event.vendors (id, event_id, name) values (pg_temp.fixture(31), pg_temp.fixture(11), 'Scenleverantören');
insert into event.vendor_contacts (event_id, vendor_id, name, email)
values (pg_temp.fixture(11), pg_temp.fixture(31), 'Kontakt', 'kontakt@example.invalid');
select lives_ok($$insert into event.vendor_contracts (event_id, vendor_id, title, status, signed_on)
  values (pg_temp.fixture(11), pg_temp.fixture(31), 'Scenhyra', 'signed', current_date)$$,
  'Avtal kan kopplas till en leverantör inom eventet');
insert into event.budget_categories (id, event_id, name, direction)
values (pg_temp.fixture(32), pg_temp.fixture(11), 'Scenkostnader', 'expense');
insert into event.budget_lines (id, event_id, category_id, name, planned_ore)
values (pg_temp.fixture(33), pg_temp.fixture(11), pg_temp.fixture(32), 'Hyra', 120000);
insert into event.budget_entries (event_id, line_id, description, amount_ore, status, paid_on) values
  (pg_temp.fixture(11), pg_temp.fixture(33), 'Beställning', 50000, 'committed', null),
  (pg_temp.fixture(11), pg_temp.fixture(33), 'Faktura', 80000, 'invoiced', null),
  (pg_temp.fixture(11), pg_temp.fixture(33), 'Betald faktura', 70000, 'paid', current_date),
  (pg_temp.fixture(11), pg_temp.fixture(33), 'Kreditering', -10000, 'invoiced', null),
  (pg_temp.fixture(11), pg_temp.fixture(33), 'Avbruten', 100000, 'cancelled', null);
select is((select array[committed_ore, invoiced_ore, paid_ore, forecast_ore] from event.v_budget_line_status),
  array[190000, 140000, 70000, 190000]::numeric[], 'Budgetvyn summerar nivåerna och räknar med krediteringar');
select ok(exists (select from audit.log where event_id = pg_temp.fixture(11)
  and table_name = 'program_slots' and actor_id = pg_temp.fixture(2) and 'status' = any(changed_keys)),
  'Publicering loggas med event, aktör och ändrat fält');
update event.vendor_contacts set email = 'ny-kontakt@example.invalid';
select ok(exists (select from audit.log where table_name = 'vendor_contacts' and action = 'update'
  and changed_keys = array['revision']), 'Kontaktändring loggas som en ny revision');
select ok(exists (select from audit.log where table_name = 'vendor_contacts'
  and not (new_data ?| array['name','email','phone','title'])), 'Ändringsloggen kopierar inga kontaktuppgifter');
select throws_ok($$delete from audit.log where event_id = pg_temp.fixture(11)$$,
  '42501', null, 'Eventadministratören kan inte radera ändringsloggen');

select pg_temp.login(3, 'aal1');
select is((select count(*)::integer from event.v_budget_line_status), 0, 'Budget kräver MFA även för en egen roll');
select pg_temp.login(3);
select is((select count(*)::integer from event.v_budget_line_status), 1, 'Budgetläsaren ser sitt event vid AAL2');

select pg_temp.login(1);
select is((select count(*)::integer from event.v_budget_line_status), 0, 'Planeraren kan inte läsa budgeten');
select is((select count(*)::integer from event.vendors), 1, 'Planeraren kan läsa leverantörer');
select is((select count(*)::integer from event.vendor_contacts), 0, 'Leverantörsläsning ger ingen tillgång till kontakter');
select throws_ok($$update event.program_slots set title = 'Ogranskad ändring' where id = pg_temp.fixture(27)$$,
  '42501', null, 'Programredigeraren kan inte ändra en publicerad rad');
select throws_ok($$delete from event.program_slots where id = pg_temp.fixture(27)$$,
  '42501', null, 'Programredigeraren kan inte ta bort en publicerad rad');

select pg_temp.login(4);
select is((select count(*)::integer from event.tasks), 0, 'Inloggad besökare kan inte läsa planeringen');
reset role;
select set_config('request.jwt.claims', '{}', true);
set local role anon;
select is((select array_agg(title) from pub.program), array['Konsert'], 'Publikt program visar publicerade pass för synliga event');
select is((select array_agg(name) from pub.map_pois), array['Entré'], 'Publik karta visar bara publicerade publika platser');
select throws_ok($$select * from event.program_slots$$, '42501', null, 'Anon kan inte läsa bastabellen');
reset role;

select * from finish();
rollback;
