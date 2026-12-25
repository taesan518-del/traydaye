-- Two people asking for the same username at the same moment: one gets it. The sessions commit, so
-- the test uses random IDs and removes what it created.
begin;
select plan(7);
create extension if not exists dblink with schema extensions;
create temp table ctx as select gen_random_uuid() as u, gen_random_uuid() as v, 'race_' || substr(md5(random()::text), 1, 10) as name;
select extensions.dblink_connect(c, format('host=%s port=%s dbname=%s user=postgres password=postgres',
  host(inet_server_addr()), inet_server_port(), current_database())) from unnest(array['setup', 'a', 'b']) as c;
create function pg_temp.q(c text, s text) returns text language sql as $$ select r from extensions.dblink(c, s) as t(r text) $$;
select extensions.dblink_exec('setup', format(
  $$insert into auth.users (id, email, email_confirmed_at, created_at, aud, role) select x, x || '@race.example.test', now(), now(), 'authenticated', 'authenticated' from unnest(array[%L, %L]::uuid[]) x$$, u, v)) from ctx;

select extensions.dblink_exec('a', 'begin');
select is(pg_temp.q('a', format($$select public.join_traydaye(%L, 'Ana', 'One', %L, '1.0.0', 'ios') ->> 'status'$$, u, name)), 'joined', 'the first to ask gets the username') from ctx;
select extensions.dblink_send_query('b', format($$select public.join_traydaye(%L, 'Bo', 'Two', %L, '1.0.0', 'ios') ->> 'status'$$, v, upper(name))) from ctx;
select pg_sleep(0.3);
select is(extensions.dblink_is_busy('b'), 1, 'the second waits');
select extensions.dblink_exec('a', 'commit');
create temp table second as select r from extensions.dblink_get_result('b') as t(r text);
select count(*) from extensions.dblink_get_result('b') as t(r text);
select is((select r from second), 'username_taken', 'and is told it is taken');
select is(pg_temp.q('setup', format('select count(*)::text from public.profiles where username = %L', name)), '1', 'one member has it') from ctx;
select is(pg_temp.q('setup', format('select count(*)::text from public.analytics_delivery where actor_id = %L', v)), '0', 'the other has not joined') from ctx;
-- A username is free again once its account has gone.
select extensions.dblink_exec('setup', format('delete from auth.users where id = %L', u)) from ctx;
select is(pg_temp.q('setup', format($$select public.join_traydaye(%L, 'Bo', 'Two', %L, '1.0.0', 'ios') ->> 'status'$$, v, name)), 'joined', 'a deleted member''s username can be used again') from ctx;
select extensions.dblink_exec('setup', format('delete from auth.users where id = %L', v)) from ctx;
select is(pg_temp.q('setup', format('select count(*)::text from auth.users where id in (%L, %L)', u, v)), '0', 'the test cleans up after itself') from ctx;
select extensions.dblink_disconnect(c) from unnest(array['setup', 'a', 'b']) as c;
select * from finish();
rollback;
