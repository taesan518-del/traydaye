-- Two people redeeming the same invite at the same moment: exactly one wins.
--
-- This needs two real, concurrent sessions, so it uses dblink to open them. Those sessions commit,
-- so the test uses fresh random IDs and deletes what it created at the end. It connects over the
-- container network with the local default password (local development only).
begin;
select plan(6);

create extension if not exists dblink with schema extensions;

create temp table t_ctx as
select
  gen_random_uuid() as user_a,
  gen_random_uuid() as user_b,
  format('host=%s port=%s dbname=%s user=postgres password=postgres',
         host(inet_server_addr()), inet_server_port(), current_database()) as conninfo;

select extensions.dblink_connect('setup', (select conninfo from t_ctx));
select extensions.dblink_connect('a', (select conninfo from t_ctx));
select extensions.dblink_connect('b', (select conninfo from t_ctx));

-- Committed fixtures.
select extensions.dblink_exec('setup', format(
  $$insert into auth.users (id, email, email_confirmed_at, aud, role) values
      (%L, %L, now(), 'authenticated', 'authenticated'),
      (%L, %L, now(), 'authenticated', 'authenticated')$$,
  user_a, user_a || '@race.example.test', user_b, user_b || '@race.example.test'))
from t_ctx;

create temp table t_invite as
select code from extensions.dblink('setup',
  $$select private.issue_invite('Race', now() + interval '1 hour')$$) as t(code text);

-- Session A redeems and holds its transaction open.
select extensions.dblink_exec('a', 'begin');
select extensions.dblink_exec('a', 'set local role service_role');
create temp table t_result_a as
select r from extensions.dblink('a', format(
  $$select public.redeem_invite(%L, %L, '1.0.0', 'ios')::text$$,
  (select user_a from t_ctx), (select code from t_invite))) as t(r text);

-- Session B tries the same code while A is uncommitted.
select extensions.dblink_exec('b', 'begin');
select extensions.dblink_exec('b', 'set local role service_role');
select extensions.dblink_send_query('b', format(
  $$select public.redeem_invite(%L, %L, '1.0.0', 'android')::text$$,
  (select user_b from t_ctx), (select code from t_invite)));

select pg_sleep(0.5);
select is(extensions.dblink_is_busy('b'), 1, 'the second redemption waits on the invite lock');

select extensions.dblink_exec('a', 'commit');

create temp table t_result_b as
select r from extensions.dblink_get_result('b') as t(r text);
-- An async query must be drained until it returns no more results.
select count(*) from extensions.dblink_get_result('b') as t(r text);
select extensions.dblink_exec('b', 'commit');

select is((select r::jsonb ->> 'status' from t_result_a), 'redeemed', 'the first redemption succeeds');
select is((select r::jsonb ->> 'status' from t_result_b), 'invalid_invite', 'the concurrent second redemption is refused');

select is(
  (select n from extensions.dblink('setup', format(
     $$select count(*)::int from public.profiles where id in (%L, %L)$$,
     (select user_a from t_ctx), (select user_b from t_ctx))) as t(n int)),
  1, 'exactly one profile was created');
select is(
  (select u from extensions.dblink('setup', format(
     $$select used_by from public.cohort_invites where code = %L$$,
     (select code from t_invite))) as t(u uuid)),
  (select user_a from t_ctx), 'the invite belongs to the winner');

-- Clean up the committed rows; the cascade removes the profile, invite and outbox row.
select extensions.dblink_exec('setup', format(
  $$delete from auth.users where id in (%L, %L)$$, user_a, user_b))
from t_ctx;
select is(
  (select n from extensions.dblink('setup', format(
     $$select count(*)::int from public.cohort_invites where code = %L$$,
     (select code from t_invite))) as t(n int)),
  0, 'clean-up removed the test invite');

select extensions.dblink_disconnect('setup');
select extensions.dblink_disconnect('a');
select extensions.dblink_disconnect('b');

select * from finish();
rollback;
