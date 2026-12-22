-- Codex re-review, findings 1, 2 and 4: preview, join, delete, cleanup and sending a code can
-- overlap for the same invite or account. Each case holds one real session open, starts the other
-- step in a second session, then commits the first. 13_account_order_matrix covers every pair.
--
-- The sessions commit, so fixtures use random addresses and are removed at the end.
begin;
select plan(37);
create extension if not exists dblink with schema extensions;

create temp table t_made (user_id uuid, code text);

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
create function pg_temp.new_invite() returns text language plpgsql as $$
declare v text := pg_temp.run('setup', $q$select private.issue_invite('Racer', now() + interval '1 hour')$q$);
begin
  insert into t_made (code) values (v);
  return v;
end $$;
create function pg_temp.n(p_sql text) returns int language sql as $$ select pg_temp.run('setup', p_sql)::int $$;
create function pg_temp.users(p_id uuid) returns int language sql as $$
  select pg_temp.n(format('select count(*)::text from auth.users where id = %L', p_id)) $$;
create function pg_temp.join_sql(p_id uuid, p_code text) returns text language sql as $$
  select format($q$select public.redeem_invite(%L, %L, '1.0.0', 'ios')::text$q$, p_id, p_code) $$;
create function pg_temp.preview_sql(p_id uuid, p_code text) returns text language sql as $$
  select format($q$select public.preview_invite_for('race', %L, %L)::text$q$, p_id, p_code) $$;
create function pg_temp.prepare_sql(p_code text, p_email text) returns text language sql as $$
  select format($q$select public.prepare_signup('race', %L, %L)::text$q$, p_code, p_email) $$;
create function pg_temp.bind_sql(p_code text, p_id uuid) returns text language sql as $$
  select format($q$select public.bind_signup(%L, %L)::text$q$, p_code, p_id) $$;

select pg_temp.connect('setup');
select pg_temp.connect('a');
select pg_temp.connect('b');

-- Finding 1: preview against removal and freeze ----------------------------------------------
create temp table c1 as select pg_temp.new_user(true, '1 minute') as u, pg_temp.new_invite() as code;
select pg_temp.hold(format('delete from auth.users where id = %L returning id::text', u)) from c1;
select ok(pg_temp.waits(pg_temp.preview_sql(u, code)), 'a preview waits for Auth removing the account') from c1;
create temp table c1r as select pg_temp.commit_then_result()::jsonb as r;
select ok(not (r ? 'display_name'), 'a preview that loses to removal gets no name') from c1r;
select is(r ->> 'status', 'no_account', 'and is told there is no account') from c1r;
select ok(not (pg_temp.run('b', pg_temp.preview_sql(u, code))::jsonb ? 'display_name'),
  'a preview after removal gets no name') from c1;

create temp table c2 as select pg_temp.new_user(true, '1 minute') as u, pg_temp.new_invite() as code;
select pg_temp.hold(format('select public.begin_account_deletion(%L)::text', u)) from c2;
select ok(pg_temp.waits(pg_temp.preview_sql(u, code)), 'a preview waits for a freeze in progress') from c2;
select is(pg_temp.commit_then_result()::jsonb, '{"status":"account_deleting"}', 'and then gets no name');

create temp table c3 as select pg_temp.new_user(true, '1 minute') as u, pg_temp.new_invite() as code;
select is(pg_temp.run('a', pg_temp.preview_sql(u, code))::jsonb, '{"status":"valid","display_name":"Racer"}',
  'a live pending caller still previews the name') from c3;

-- Finding 2: cleanup against joining, verifying and sending -----------------------------------
create temp table c4 as select pg_temp.new_user(true, '61 minutes') as u, pg_temp.new_invite() as code;
select is(pg_temp.hold(pg_temp.join_sql(u, code))::jsonb ->> 'status', 'redeemed', 'a 61-minute-old account joins') from c4;
select ok(pg_temp.waits('select private.cleanup_accounts()::text'), 'cleanup waits for the join in progress');
select pg_temp.commit_then_result();
select is(pg_temp.users(u), 1, 'cleanup keeps the account that joined') from c4;
select is(pg_temp.n(format('select count(*)::text from public.profiles where id = %L', u)), 1, 'with its profile') from c4;
select is(pg_temp.run('setup', format('select used_by::text from public.cohort_invites where code = %L', code)), u::text,
  'its used invite') from c4;
select is(pg_temp.n(format('select count(*)::text from public.analytics_delivery where actor_id = %L', u)), 1,
  'and its queued sign_up') from c4;

create temp table c5 as select pg_temp.new_user(true, '61 minutes') as u, pg_temp.new_invite() as code;
select pg_temp.hold('select private.cleanup_accounts()::text');
select ok(pg_temp.waits(pg_temp.join_sql(u, code)), 'a join waits for a cleanup in progress') from c5;
select is(pg_temp.commit_then_result()::jsonb ->> 'status', 'email_unverified', 'and is refused if cleanup won');
select is(pg_temp.n(format('select count(*)::text from public.cohort_invites where code = %L and used_by is null', code)), 1,
  'leaving the invite usable') from c5;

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
create temp table c8 as select pg_temp.new_invite() as code, gen_random_uuid() || '@race.example.test' as mail;
select is(pg_temp.hold(pg_temp.prepare_sql(code, mail))::jsonb ->> 'send', 'invite', 'the first start may send') from c8;
select ok(pg_temp.waits(pg_temp.prepare_sql(code, mail)), 'an overlapping start for the same address waits') from c8;
select is(pg_temp.commit_then_result()::jsonb ->> 'send', 'none', 'and may not send again');

create temp table c9 as select pg_temp.new_invite() as code1, pg_temp.new_invite() as code2,
  gen_random_uuid() || '@race.example.test' as mail;
select pg_temp.hold(pg_temp.prepare_sql(code1, mail)) from c9;
select ok(pg_temp.waits(pg_temp.prepare_sql(code2, mail)), 'so does a start for the same address on another invite') from c9;
select is(pg_temp.commit_then_result()::jsonb ->> 'send', 'none', 'which may not send again either');

-- A typo corrected while the first email is still being sent: Auth creates the typo's user late.
create temp table c10 as select pg_temp.new_invite() as code, gen_random_uuid() as typo,
  gen_random_uuid() || '@race.example.test' as right_mail;
select pg_temp.run('a', pg_temp.prepare_sql(code, typo || '@race.example.test')) from c10;
select pg_temp.hold(pg_temp.prepare_sql(code, right_mail)) from c10;
select extensions.dblink_exec('setup', format(
  $q$insert into auth.users (id, email, created_at, aud, role) values (%L, %L, now(), 'authenticated', 'authenticated')$q$,
  typo, typo || '@race.example.test')) from c10;
insert into t_made (user_id) select typo from c10;
select ok(pg_temp.waits(pg_temp.bind_sql(code, typo)), 'binding the typo waits for the correction') from c10;
select is(pg_temp.commit_then_result()::jsonb ->> 'status', 'superseded', 'and is superseded by it');
select is(pg_temp.users(typo), 0, 'so the typo leaves no unverified account behind') from c10;
select is(pg_temp.run('a', pg_temp.prepare_sql(code, right_mail))::jsonb ->> 'send', 'none',
  'while the corrected address stays the invite''s pending sign-up') from c10;

-- A bind interrupted by someone redeeming the invite.
create temp table c11 as select pg_temp.new_invite() as code, pg_temp.new_user(true, '1 minute') as joiner, gen_random_uuid() as late;
select pg_temp.run('a', pg_temp.prepare_sql(code, late || '@race.example.test')) from c11;
select extensions.dblink_exec('setup', format(
  $q$insert into auth.users (id, email, created_at, aud, role) values (%L, %L, now(), 'authenticated', 'authenticated')$q$,
  late, late || '@race.example.test')) from c11;
insert into t_made (user_id) select late from c11;
select pg_temp.hold(pg_temp.join_sql(joiner, code)) from c11;
select ok(pg_temp.waits(pg_temp.bind_sql(code, late)), 'a bind waits for a redemption of the same invite') from c11;
select is(pg_temp.commit_then_result()::jsonb ->> 'status', 'invalid_invite', 'and finds the invite used');
select is(pg_temp.users(late), 0, 'leaving no untracked unverified account') from c11;
select is(pg_temp.n(format('select count(*)::text from public.profiles where id = %L', joiner)), 1,
  'and the person who joined is untouched') from c11;

-- Entering the code just as another address takes the invite over: the verified user is kept.
create temp table c12 as select pg_temp.new_invite() as code, pg_temp.new_user(false, '1 minute') as u,
  gen_random_uuid() || '@race.example.test' as other;
select pg_temp.run('a', pg_temp.prepare_sql(code, u || '@race.example.test')) from c12;
select pg_temp.hold(format('update auth.users set email_confirmed_at = now() where id = %L returning id::text', u)) from c12;
select ok(pg_temp.waits(pg_temp.prepare_sql(code, other)), 'a change of address waits for a verification in progress') from c12;
select is(pg_temp.commit_then_result()::jsonb ->> 'send', 'invite', 'then goes ahead');
select is(pg_temp.users(u), 1, 'without removing the user who verified') from c12;
select is(pg_temp.run('a', pg_temp.join_sql(u, code))::jsonb ->> 'status', 'redeemed', 'who can still join') from c12;

-- Clean up the committed rows.
select extensions.dblink_exec('setup', format('delete from auth.users where id = %L', user_id)) from t_made where user_id is not null;
select extensions.dblink_exec('setup', format('delete from public.cohort_invites where code = %L', code)) from t_made where code is not null;
select extensions.dblink_exec('setup', $$delete from private.invite_failures where client_key = 'race'$$);
select is(pg_temp.n($$select count(*)::text from auth.users where email like '%@race.example.test'$$), 0,
  'clean-up removed the test accounts');
select is(pg_temp.n($$select count(*)::text from public.cohort_invites where display_name = 'Racer'$$), 0,
  'and the test invites');

select extensions.dblink_disconnect('setup');
select extensions.dblink_disconnect('a');
select extensions.dblink_disconnect('b');
select * from finish();
rollback;
