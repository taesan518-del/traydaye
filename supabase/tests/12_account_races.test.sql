-- Codex re-review, findings 1, 2 and 4: join, delete, cleanup and sending a code can
-- overlap for the same account. Each case holds one real session open, starts the other
-- step in a second session, then commits the first. 13_account_order_matrix covers every pair.
--
-- The sessions commit, so fixtures use random addresses and are removed at the end.
begin;
select plan(18);
create extension if not exists dblink with schema extensions;

create temp table t_made (user_id uuid);

create function pg_temp.connect(p_name text) returns void language sql as $$
  select extensions.dblink_connect(p_name, format(
    'host=%s port=%s dbname=%s user=postgres password=postgres',
    host(inet_server_addr()), inet_server_port(), current_database()));
$$;
create function pg_temp.run(p_conn text, p_sql text) returns text language sql as $$
  select r from extensions.dblink(p_conn, p_sql) as t(r text);
$$;
-- Runs p_sql in session a and leaves its transaction open.
create function pg_temp.hold(p_sql text) returns text language plpgsql as $$
begin
  perform extensions.dblink_exec('a', 'begin');
  return pg_temp.run('a', p_sql);
end $$;
-- Starts p_sql in session b; true if it has to wait.
create function pg_temp.waits(p_sql text) returns boolean language plpgsql as $$
begin
  perform extensions.dblink_send_query('b', p_sql);
  perform pg_sleep(0.3);
  return extensions.dblink_is_busy('b') = 1;
end $$;
-- Commits session a and returns session b's answer.
create function pg_temp.commit_then_result() returns text language plpgsql as $$
declare v text;
begin
  perform extensions.dblink_exec('a', 'commit');
  select r into v from extensions.dblink_get_result('b') as t(r text);
  perform * from extensions.dblink_get_result('b') as t(r text);
  return v;
end $$;
create function pg_temp.new_user(p_confirmed boolean, p_age interval) returns uuid language plpgsql as $$
declare v uuid := gen_random_uuid();
begin
  perform extensions.dblink_exec('setup', format(
    $q$insert into auth.users (id, email, email_confirmed_at, created_at, aud, role)
       values (%L, %L, %s, now() - %L::interval, 'authenticated', 'authenticated')$q$,
    v, v || '@race.example.test', case when p_confirmed then 'now()' else 'null' end, p_age));
  insert into t_made (user_id) values (v);
  return v;
end $$;
create function pg_temp.n(p_sql text) returns int language sql as $$ select pg_temp.run('setup', p_sql)::int $$;
create function pg_temp.users(p_id uuid) returns int language sql as $$
  select pg_temp.n(format('select count(*)::text from auth.users where id = %L', p_id)) $$;
create function pg_temp.join_sql(p_id uuid) returns text language sql as $$
  select format($q$select public.join_traydaye(%L, 'Racer', 'Test', %L, '1.0.0', 'ios')::text$q$, p_id, left('r' || replace(p_id::text, '-', ''), 20)) $$;
create function pg_temp.prepare_sql(p_email text) returns text language sql as $$
  select format($q$select public.prepare_signup(%L)::text$q$, p_email) $$;

select pg_temp.connect('setup');
select pg_temp.connect('a');
select pg_temp.connect('b');

-- Joining against removal ------------------------------------------------------------------------
create temp table c1 as select pg_temp.new_user(true, '1 minute') as u;
select pg_temp.hold(format('delete from auth.users where id = %L returning id::text', u)) from c1;
select ok(pg_temp.waits(pg_temp.join_sql(u)), 'a join waits for Auth removing the account') from c1;
select is(pg_temp.commit_then_result()::jsonb ->> 'status', 'email_unverified', 'and is then refused');
select is(pg_temp.n(format('select count(*)::text from public.profiles where id = %L', u)), 0, 'with no profile') from c1;

-- Finding 2: cleanup against joining, verifying and sending -----------------------------------
create temp table c4 as select pg_temp.new_user(true, '61 minutes') as u;
select is(pg_temp.hold(pg_temp.join_sql(u))::jsonb ->> 'status', 'joined', 'a 61-minute-old account joins') from c4;
select ok(pg_temp.waits('select private.cleanup_accounts()::text'), 'cleanup waits for the join in progress');
select pg_temp.commit_then_result();
select is(pg_temp.users(u), 1, 'cleanup keeps the account that joined') from c4;
select is(pg_temp.n(format('select count(*)::text from public.profiles where id = %L', u)), 1, 'with its profile') from c4;
select is(pg_temp.n(format('select count(*)::text from public.analytics_delivery where actor_id = %L', u)), 1,
  'and its queued sign_up') from c4;

create temp table c5 as select pg_temp.new_user(true, '61 minutes') as u;
select pg_temp.hold('select private.cleanup_accounts()::text');
select ok(pg_temp.waits(pg_temp.join_sql(u)), 'a join waits for a cleanup in progress') from c5;
select is(pg_temp.commit_then_result()::jsonb ->> 'status', 'email_unverified', 'and is refused if cleanup won');

create temp table c6 as select pg_temp.new_user(false, '61 minutes') as u;
select pg_temp.hold(format(
  'update auth.users set email_confirmed_at = now(), last_sign_in_at = now() where id = %L returning id::text', u)) from c6;
select pg_temp.waits('select private.cleanup_accounts()::text');
select pg_temp.commit_then_result();
select is(pg_temp.users(u), 1, 'cleanup keeps someone who has just entered their code') from c6;

create temp table c7 as select pg_temp.new_user(false, '61 minutes') as u;
select pg_temp.hold(format(
  'update auth.users set invited_at = now(), confirmation_sent_at = now() where id = %L returning id::text', u)) from c7;
select pg_temp.waits('select private.cleanup_accounts()::text');
select pg_temp.commit_then_result();
select is(pg_temp.users(u), 1, 'cleanup keeps someone who has just been sent a code') from c7;

-- Finding 4: overlapping starts -----------------------------------------------------------------
create temp table c8 as select gen_random_uuid() || '@race.example.test' as mail;
select is(pg_temp.hold(pg_temp.prepare_sql(mail))::jsonb ->> 'send', 'invite', 'the first start may send') from c8;
select ok(pg_temp.waits(pg_temp.prepare_sql(mail)), 'an overlapping start for the same address waits') from c8;
select is(pg_temp.commit_then_result()::jsonb ->> 'send', 'none', 'and may not send again');

-- Asking for a code just as the last one is entered.
create temp table c12 as select pg_temp.new_user(false, '1 minute') as u;
select pg_temp.hold(format('update auth.users set email_confirmed_at = now() where id = %L returning id::text', u)) from c12;
select pg_temp.waits(pg_temp.prepare_sql(u || '@race.example.test')) from c12;
select pg_temp.commit_then_result();
select is(pg_temp.users(u), 1, 'asking for a code never removes someone who has just verified') from c12;
select is(pg_temp.run('a', pg_temp.join_sql(u))::jsonb ->> 'status', 'joined', 'who can still join') from c12;
select extensions.dblink_exec('setup', format('delete from private.code_sends where email_hash in (private.email_hash(%L), private.email_hash(%L))',
  (select mail from c8), (select u || '@race.example.test' from c12)));

-- Clean up the committed rows.
select extensions.dblink_exec('setup', format('delete from auth.users where id = %L', user_id)) from t_made where user_id is not null;
select is(pg_temp.n($$select count(*)::text from auth.users where email like '%@race.example.test'$$), 0,
  'clean-up removed the test accounts');

select extensions.dblink_disconnect('setup');
select extensions.dblink_disconnect('a');
select extensions.dblink_disconnect('b');
select * from finish();
rollback;
