-- Codex finding 2: deletion and redemption of the same account are serialized, in either order.
--
-- Like 05_invite_concurrency, this needs two real sessions, so it uses dblink. Those sessions
-- commit, so the test uses fresh random IDs and deletes what it created at the end.
begin;
select plan(9);

create extension if not exists dblink with schema extensions;

create temp table r_ctx as
select
  gen_random_uuid() as user_c,
  gen_random_uuid() as user_d,
  format('host=%s port=%s dbname=%s user=postgres password=postgres',
         host(inet_server_addr()), inet_server_port(), current_database()) as conninfo;

select extensions.dblink_connect('setup', (select conninfo from r_ctx));
select extensions.dblink_connect('a', (select conninfo from r_ctx));
select extensions.dblink_connect('b', (select conninfo from r_ctx));

select extensions.dblink_exec('setup', format(
  $$insert into auth.users (id, email, email_confirmed_at, created_at, aud, role) values
      (%L, %L, now(), now(), 'authenticated', 'authenticated'),
      (%L, %L, now(), now(), 'authenticated', 'authenticated')$$,
  user_c, user_c || '@race.example.test', user_d, user_d || '@race.example.test'))
from r_ctx;

create temp table r_invites as
select
  (select code from extensions.dblink('setup',
     $$select private.issue_invite('Cat', now() + interval '1 hour')$$) as t(code text)) as code_c,
  (select code from extensions.dblink('setup',
     $$select private.issue_invite('Dev', now() + interval '1 hour')$$) as t(code text)) as code_d;

-- Order 1: the freeze holds its transaction open; a redemption arrives meanwhile. -----------
select extensions.dblink_exec('a', 'begin');
select extensions.dblink_exec('a', 'set local role service_role');
select * from extensions.dblink('a', format(
  $$select public.begin_account_deletion(%L)::text$$, (select user_c from r_ctx))) as t(r text);

select extensions.dblink_exec('b', 'begin');
select extensions.dblink_exec('b', 'set local role service_role');
select extensions.dblink_send_query('b', format(
  $$select public.redeem_invite(%L, %L, '1.0.0', 'ios')::text$$,
  (select user_c from r_ctx), (select code_c from r_invites)));
select pg_sleep(0.5);
select is(extensions.dblink_is_busy('b'), 1, 'a redemption waits for a deletion in progress on the same account');

select extensions.dblink_exec('a', 'commit');
create temp table r_result_1 as select r from extensions.dblink_get_result('b') as t(r text);
select count(*) from extensions.dblink_get_result('b') as t(r text);
select extensions.dblink_exec('b', 'commit');

select is((select r::jsonb from r_result_1), '{"status":"account_deleting"}'::jsonb,
  'and is then refused without a name');
select is(
  (select n from extensions.dblink('setup', format(
     $$select count(*)::int from public.profiles where id = %L$$, (select user_c from r_ctx))) as t(n int)),
  0, 'no profile was created');
select is(
  (select u from extensions.dblink('setup', format(
     $$select used_by::text from public.cohort_invites where code = %L$$, (select code_c from r_invites))) as t(u text)),
  null, 'the invite stays unused');

-- Order 2: the redemption holds its transaction open; a freeze arrives meanwhile. -----------
select extensions.dblink_exec('a', 'begin');
select extensions.dblink_exec('a', 'set local role service_role');
create temp table r_result_2 as
select r from extensions.dblink('a', format(
  $$select public.redeem_invite(%L, %L, '1.0.0', 'ios')::text$$,
  (select user_d from r_ctx), (select code_d from r_invites))) as t(r text);

select extensions.dblink_exec('b', 'begin');
select extensions.dblink_exec('b', 'set local role service_role');
select extensions.dblink_send_query('b', format(
  $$select public.begin_account_deletion(%L)::text$$, (select user_d from r_ctx)));
select pg_sleep(0.5);
select is(extensions.dblink_is_busy('b'), 1, 'a deletion waits for a redemption in progress on the same account');

select extensions.dblink_exec('a', 'commit');
select count(*) from extensions.dblink_get_result('b') as t(r text);
select count(*) from extensions.dblink_get_result('b') as t(r text);
select extensions.dblink_exec('b', 'commit');

select is((select r::jsonb ->> 'status' from r_result_2), 'redeemed', 'the redemption that came first completes');
select isnt(
  (select f from extensions.dblink('setup', format(
     $$select deleting_at::text from public.profiles where id = %L$$, (select user_d from r_ctx))) as t(f text)),
  null, 'then the deletion freezes the new profile');
select is(
  (select n from extensions.dblink('setup', format(
     $$select count(*)::int from public.analytics_delivery where actor_id = %L$$, (select user_d from r_ctx))) as t(n int)),
  0, 'and cancels its sign_up');

-- Clean up the committed rows.
select extensions.dblink_exec('setup', format(
  $$delete from auth.users where id in (%L, %L)$$, user_c, user_d))
from r_ctx;
select extensions.dblink_exec('setup', format(
  $$delete from public.cohort_invites where code in (%L, %L)$$, code_c, code_d))
from r_invites;
select is(
  (select n from extensions.dblink('setup', format(
     $$select count(*)::int from auth.users where id in (%L, %L)$$,
     (select user_c from r_ctx), (select user_d from r_ctx))) as t(n int)),
  0, 'clean-up removed the test accounts');

select extensions.dblink_disconnect('setup');
select extensions.dblink_disconnect('a');
select extensions.dblink_disconnect('b');

select * from finish();
rollback;
