#!/usr/bin/env node

import { readFile, readdir } from 'node:fs/promises';
import { createRequire } from 'node:module';
import { resolve } from 'node:path';
import { pathToFileURL } from 'node:url';

const migrationsDir = new URL('../migrations/', import.meta.url);
const testsDir = new URL('./database/', import.meta.url);
const foundationMigration = '202612080000_core_foundation.sql';
const foundationTest = '00_foundation.test.sql';

const supabaseStubs = `
create role anon nologin;
create role authenticated nologin;
create role service_role nologin bypassrls;
create role supabase_auth_admin nologin;

create schema extensions;
grant usage on schema extensions to anon, authenticated, service_role;
create schema auth authorization supabase_auth_admin;
grant usage on schema auth to anon, authenticated, service_role;

set role supabase_auth_admin;
create table auth.users (
  id uuid primary key,
  email text,
  email_confirmed_at timestamptz,
  raw_app_meta_data jsonb,
  raw_user_meta_data jsonb
);
create function auth.jwt() returns jsonb language sql stable set search_path = '' as $$
  select nullif(current_setting('request.jwt.claims', true), '')::jsonb
$$;
create function auth.uid() returns uuid language sql stable set search_path = '' as $$
  select (auth.jwt()->>'sub')::uuid
$$;
reset role;

create schema storage;
create table storage.buckets (
  id text primary key,
  name text,
  public boolean,
  file_size_limit bigint,
  allowed_mime_types text[]
);
create table storage.objects (
  id uuid primary key default gen_random_uuid(),
  bucket_id text references storage.buckets(id),
  name text
);
grant usage on schema storage to anon, authenticated, service_role;
grant select, insert, update, delete on storage.objects to anon, authenticated, service_role;
alter table storage.objects enable row level security;

create publication supabase_realtime;
`;

// Samma anropssignaturer som sviterna använder från pgTAP. Kontroll av
// plan, antalet resultat och finish görs i Node även när tester byter roll.
const assertions = `
create function extensions.plan(n integer) returns integer language sql as $$ select n $$;
create function extensions.finish() returns boolean language sql as $$ select true $$;
create function extensions.ok(condition boolean, description text) returns text language sql as $$
  select case when condition is true then 'ok - ' else 'not ok - ' end || description
$$;
create function extensions.is(actual anyelement, expected anyelement, description text)
returns text language sql as $$
  select extensions.ok(actual is not distinct from expected, description) ||
    case when actual is distinct from expected then
      format(' (fick %L, väntade %L)', actual, expected)
    else '' end
$$;
create function extensions.lives_ok(stmt text, description text) returns text language plpgsql as $$
begin
  execute stmt;
  return extensions.ok(true, description);
exception when others then
  return extensions.ok(false, description || format(' (fick %s: %s)', sqlstate, sqlerrm));
end;
$$;
create function extensions.throws_ok(stmt text, code text, msg text, description text)
returns text language plpgsql as $$
begin
  execute stmt;
  return extensions.ok(false, description || ' (inget fel kastades)');
exception when others then
  if sqlstate = code and (msg is null or sqlerrm = msg) then
    return extensions.ok(true, description);
  end if;
  return extensions.ok(false, description || format(' (fick %s: %s, väntade %s: %s)',
    sqlstate, sqlerrm, code, coalesce(msg, 'valfritt felmeddelande')));
end;
$$;
`;

function sqlError(error) {
  return [error.message, error.code && `SQLSTATE ${error.code}`, error.detail, error.where]
    .filter(Boolean).join('\n  ');
}

async function runSuite(db, file) {
  const sql = await readFile(new URL(file, testsDir), 'utf8');
  const pgTapExtension = /^create extension if not exists pgtap with schema extensions;$/im;
  if (!pgTapExtension.test(sql)) {
    throw new Error('Kan inte hitta raden som laddar pgTAP.');
  }

  const results = await db.exec(sql.replace(pgTapExtension, '-- pgTAP-ersättningar laddade lokalt'));
  const rows = results.flatMap(result => result.rows);
  const plans = rows.flatMap(row => 'plan' in row ? [row.plan] : []);
  const finishes = rows.filter(row => row.finish === true);
  const checks = rows.flatMap(row => ['ok', 'is', 'lives_ok', 'throws_ok']
    .filter(name => name in row).map(name => row[name]));
  const failures = checks.filter(check => typeof check !== 'string' || !check.startsWith('ok - '));

  for (const failure of failures) console.error(`  ${failure}`);
  if (plans.length !== 1 || plans[0] <= 0 || plans[0] !== checks.length || finishes.length !== 1) {
    throw new Error(`Ogiltig testplan (${plans.join(', ') || 'saknas'}), ${checks.length} resultat, ${finishes.length} finish.`);
  }
  if (failures.length > 0) throw new Error(`${failures.length} av ${checks.length} kontroller misslyckades.`);
  return checks.length;
}

async function main() {
  const args = process.argv.slice(2);
  if (args.some(arg => arg !== '--foundation-only')) {
    throw new Error('Användning: node supabase/tests/run-pglite.mjs [--foundation-only]');
  }
  const dependencyDir = process.env.PGLITE_DIR;
  if (!dependencyDir) throw new Error('Ange PGLITE_DIR enligt supabase/README.md.');
  const require = createRequire(resolve(dependencyDir, 'package.json'));
  const { PGlite } = await import(pathToFileURL(require.resolve('@electric-sql/pglite')));
  const { pgcrypto } = await import(pathToFileURL(require.resolve('@electric-sql/pglite/contrib/pgcrypto')));

  const foundationOnly = args.includes('--foundation-only');
  const migrations = foundationOnly ? [foundationMigration]
    : (await readdir(migrationsDir)).filter(file => file.endsWith('.sql')).sort();
  const tests = foundationOnly ? [foundationTest]
    : (await readdir(testsDir)).filter(file => file.endsWith('.test.sql')).sort();
  if (migrations.length === 0 || tests.length === 0) throw new Error('Migrationer eller tester saknas.');

  const db = await PGlite.create({ extensions: { pgcrypto } });
  try {
    await db.exec(supabaseStubs);
    for (const file of migrations) {
      try {
        await db.exec(await readFile(new URL(file, migrationsDir), 'utf8'));
        console.log(`OK migration ${file}`);
      } catch (error) {
        throw new Error(`Migration ${file} misslyckades\n  ${sqlError(error)}`);
      }
    }

    await db.exec(assertions);
    let passedSuites = 0;
    let passedChecks = 0;
    for (const file of tests) {
      try {
        const checks = await runSuite(db, file);
        passedSuites++;
        passedChecks += checks;
        console.log(`OK ${file} (${checks} kontroller)`);
      } catch (error) {
        console.error(`FEL ${file}\n  ${sqlError(error)}`);
        await db.exec('rollback; reset role;');
      }
    }
    console.log(`\n${migrations.length} migrationer körda. ${passedSuites}/${tests.length} sviter godkända (${passedChecks} kontroller i godkända sviter).`);
    if (passedSuites !== tests.length) process.exitCode = 1;
  } finally {
    await db.close();
  }
}

main().catch(error => {
  console.error(error.message);
  process.exitCode = 1;
});
