begin;
create extension if not exists pgtap with schema extensions;
set local search_path = extensions, public;
select plan(27);
create function pg_temp.e(n integer) returns uuid language sql immutable as $$
 select ('50000000-0000-0000-0000-' || lpad(n::text,12,'0'))::uuid
$$;
insert into auth.users(id,email,raw_app_meta_data) values(pg_temp.e(1),'person@staff.invalid','{"kind":"staff"}');
insert into core.persons(id,profile_id,first_name) values(pg_temp.e(2),pg_temp.e(1),'Test');
insert into core.events(id,slug,year,name,starts_at,ends_at) values
 (pg_temp.e(3),'edge-test',2027,'Edge',now(),now()+interval '1 day'),
 (pg_temp.e(4),'edge-other',2028,'Annat',now(),now()+interval '1 day');
insert into core.devices(id,name,kind,event_id,secret_hash,enrolled_at) values
 (pg_temp.e(5),'Testplatta','staff_tablet',pg_temp.e(3),repeat('a',64),now());
select lives_ok($$ select core.edge_pin_set(pg_temp.e(2),pg_temp.e(3),'ABC123','scrypt$32768$8$1$' || repeat('a',32) || '$' || repeat('b',64)) $$,'scrypt-uppgift kan provisioneras');
select throws_ok($$ select core.edge_pin_set(pg_temp.e(2),pg_temp.e(3),'ABC123','bcrypt') $$, 'P0001',null,'Äldre hash avvisas');
select ok(not has_function_privilege('anon','core.edge_pin_begin(text,uuid,text,inet)','EXECUTE'),'Anon kan inte läsa verifieringshash');
select ok(not has_function_privilege('authenticated','core.edge_pin_finish(bigint,boolean)','EXECUTE'),'Klienten kan inte godkänna eget försök');
select ok(not has_function_privilege('authenticated','core.edge_pin_set(uuid,uuid,text,text)','EXECUTE'),'Klienten kan inte sätta PIN');
select ok(not has_table_privilege('anon','private.edge_pin_attempts','SELECT'),'Försöken är privata');
select ok(has_column_privilege('service_role','sponsor.sponsor_logo_versions','public_sha256','UPDATE'),'Worker kan skriva publik hash');
select is(core.edge_pin_begin(repeat('a',64),pg_temp.e(4),'ABC123','192.0.2.1'),null::jsonb,'Fel event nekas');
select is(core.edge_pin_begin(repeat('b',64),pg_temp.e(3),'ABC123','192.0.2.1'),null::jsonb,'Okänd enhet nekas');
create temp table challenge(v jsonb);
insert into challenge values(core.edge_pin_begin(repeat('a',64),pg_temp.e(3),'ABC123','192.0.2.1'));
select ok((select v->>'pin_hash' like 'scrypt$%' from challenge),'Betrodd worker får scrypt-hashen');
select ok(core.edge_pin_finish((select (v->>'attempt_id')::bigint from challenge),true) is not null,'Verifierad PIN ger skuggkonto-ID');
select is(core.edge_pin_finish((select (v->>'attempt_id')::bigint from challenge),true),null::jsonb,'Försök är engångs');
select is((select count(*)::int from audit.log where table_name='auth_attempts'),1,'Lyckad inloggning auditeras utan hemligheter');
-- Fem felaktiga försök, oberoende av enhetens/IP:ns högre gränser.
do $$ declare a jsonb; begin
 for i in 1..5 loop
  a := core.edge_pin_begin(repeat('a',64),pg_temp.e(3),'ABC123','192.0.2.1');
  perform core.edge_pin_finish((a->>'attempt_id')::bigint,false);
 end loop;
end $$;
select is((select failed_count from private.pin_credentials where person_id=pg_temp.e(2)),5,'Fem fel räknas');
select ok((select locked_until > now()+interval '14 minutes' from private.pin_credentials where person_id=pg_temp.e(2)),'Fem fel spärrar i 15 minuter');
select is(core.edge_pin_begin(repeat('a',64),pg_temp.e(3),'ABC123','192.0.2.1'),null::jsonb,'Låst person nekas');
update private.pin_credentials set locked_until=now()-interval '1 second';
truncate challenge;
insert into challenge values(core.edge_pin_begin(repeat('a',64),pg_temp.e(3),'ABC123','192.0.2.1'));
select ok((select v is not null from challenge),'Person kan försöka efter låstiden');
select is(core.edge_pin_finish((select (v->>'attempt_id')::bigint from challenge),false),null::jsonb,'Fel efter upplåsning nekas');
select is((select failed_count from private.pin_credentials where person_id=pg_temp.e(2)),1,'Räknaren återställs efter låstid');
-- Enhetsgränsen: okända koder reserverar också budget.
do $$ begin for i in 1..10 loop perform core.edge_pin_begin(repeat('a',64),pg_temp.e(3),'ZZZZZZ','192.0.2.1'); end loop; end $$;
select is((select count(*)::int from private.auth_attempts where subject=pg_temp.e(5)::text and not success),10,'Enheten begränsas till tio försök');
-- IP-gränsen gäller även okända enheter.
do $$ begin for i in 1..40 loop perform core.edge_pin_begin(repeat('b',64),pg_temp.e(3),'ZZZZZZ','192.0.2.2'); end loop; end $$;
select is((select count(*)::int from private.auth_attempts where ip='192.0.2.2'),30,'IP begränsas till trettio försök');
-- Rotation eller återkallad enhet mellan begin och finish stoppar sessionen.
delete from private.auth_attempts;
truncate challenge;
insert into challenge values(core.edge_pin_begin(repeat('a',64),pg_temp.e(3),'ABC123','192.0.2.3'));
update core.devices set revoked_at=now() where id=pg_temp.e(5);
select is(core.edge_pin_finish((select (v->>'attempt_id')::bigint from challenge),true),null::jsonb,'Återkallad enhet stoppas även efter verifiering');
update core.devices set revoked_at=null where id=pg_temp.e(5);
truncate challenge;
insert into challenge values(core.edge_pin_begin(repeat('a',64),pg_temp.e(3),'ABC123','192.0.2.3'));
select core.edge_pin_set(pg_temp.e(2),pg_temp.e(3),'ABC123','scrypt$32768$8$1$' || repeat('c',32) || '$' || repeat('d',64));
select is(core.edge_pin_finish((select (v->>'attempt_id')::bigint from challenge),true),null::jsonb,'PIN-rotation ogiltigförklarar pågående försök');
select ok(not exists(select 1 from pg_constraint where conrelid='sponsor.sponsor_logo_versions'::regclass and contype='c' and conname <> 'edge_logo_public_path' and pg_get_constraintdef(oid) like '%public_path IS NULL%'),'Äldre sökvägsconstraint ersätts');
insert into core.organizations(id,slug,name) values(pg_temp.e(6),'edge-company','Testbolag');
insert into sponsor.sponsorships(id,event_id,organization_id) values(pg_temp.e(7),pg_temp.e(3),pg_temp.e(6));
insert into sponsor.sponsor_logo_versions(id,event_id,sponsorship_id,original_path,original_mime,original_bytes)
 values(pg_temp.e(8),pg_temp.e(3),pg_temp.e(7),'events/'||pg_temp.e(3)||'/sponsors/'||pg_temp.e(7)||'/logo.svg','image/svg+xml',100);
set local role service_role;
select lives_ok($$update sponsor.sponsor_logo_versions set public_sha256=repeat('a',64),public_mime='image/png',
 public_path='events/'||pg_temp.e(3)||'/sponsors/'||pg_temp.e(7)||'/'||pg_temp.e(8)||'-'||repeat('a',64)||'.png'
 where id=pg_temp.e(8)$$,'Tjänsterollen kan spara hashad variant');
select throws_ok($$update sponsor.sponsor_logo_versions set public_sha256=repeat('b',64) where id=pg_temp.e(8)$$,
 '23514',null,'Hashen måste stämma med sökvägen');
reset role;
select throws_ok($$update sponsor.sponsor_logo_versions set public_mime=null where id=pg_temp.e(8)$$,
 '23514',null,'Sökväg utan MIME nekas');
select * from finish();
rollback;
