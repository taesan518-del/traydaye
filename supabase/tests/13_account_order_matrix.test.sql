-- Codex re-review, findings 1, 2 and 4: every ordered pair of steps on the same account. For each
-- pair, one real session runs the first step and holds its transaction open, a second session starts
-- the other step, then the first commits. Whatever the pair, afterwards:
--   - neither step fails with a database error (a deadlock would show up here)
--   - someone told they joined still has their profile, unless the removal of their account came
--     after, and exactly one queued sign_up if they are live
--   - nobody is told they joined after their account was frozen, and nobody unverified joins
--   - at most one invite email is authorized per address
-- Accounts are 61 minutes old, so cleanup is always a threat. Verified and unverified accounts
-- are both tried: 2 x 7 x 7 pairs.
begin;
select plan(99);
create extension if not exists dblink with schema extensions;

create function pg_temp.run(p_conn text, p_sql text) returns text language sql as $$
  select r from extensions.dblink(p_conn, p_sql) as t(r text);
$$;
select extensions.dblink_connect(c, format('host=%s port=%s dbname=%s user=postgres password=postgres',
  host(inet_server_addr()), inet_server_port(), current_database()))
from unnest(array['setup', 'a', 'b']) as c;

create function pg_temp.step(p_step text, u uuid) returns text language sql as $$
  select case p_step
    when 'join' then format('select public.join_traydaye(%L, ''Matrix'', ''Test'', %L, ''1.0.0'', ''ios'')::text', u, left('m' || replace(u::text, '-', ''), 20))
    when 'freeze' then format('select public.begin_account_deletion(%L)::text', u)
    when 'cleanup' then 'select private.cleanup_accounts()::text'
    when 'start' then format('select public.prepare_signup(%L)::text', u || '@matrix.example.test')
    when 'sign in' then format('select public.account_deletion_pending(%L)::text', u)
    -- What Supabase Auth and San's dashboard do directly:
    when 'verify' then format('with v as (update auth.users set email_confirmed_at = coalesce(email_confirmed_at, now()), last_sign_in_at = now() where id = %L returning 1) select count(*)::text from v', u)
    when 'remove' then format('with d as (delete from auth.users where id = %L returning 1) select count(*)::text from d', u)
  end;
$$;

create function pg_temp.pair(p_verified boolean, s1 text, s2 text) returns text language plpgsql as $$
declare
  u uuid := gen_random_uuid();
  r1 text; r2 text; err text; problem text := '';
  joined1 boolean; joined2 boolean;
  s record;
begin
  perform extensions.dblink_exec('setup', format(
    'insert into auth.users (id, email, email_confirmed_at, created_at, aud, role) values (%L, %L, %s, now() - interval ''61 minutes'', ''authenticated'', ''authenticated'')',
    u, u || '@matrix.example.test', case when p_verified then 'now()' else 'null' end));

  perform extensions.dblink_exec('a', 'begin');
  r1 := pg_temp.run('a', pg_temp.step(s1, u));
  perform extensions.dblink_send_query('b', pg_temp.step(s2, u));
  perform pg_sleep(0.03);
  perform extensions.dblink_exec('a', 'commit');
  begin
    select r into r2 from extensions.dblink_get_result('b') as t(r text);
    perform * from extensions.dblink_get_result('b') as t(r text);
  exception when others then
    err := sqlerrm;
    perform * from extensions.dblink_get_result('b', false) as t(r text);
  end;
  if err is not null then problem := problem || ' error: ' || err; end if;

  select * into s from extensions.dblink('setup', format($q$
    select (select count(*) from public.profiles where id = %1$L),
           (select count(*) from public.profiles where id = %1$L and deleting_at is null),
           (select count(*) from public.analytics_delivery where actor_id = %1$L)
  $q$, u)) as t(profiles int, live int, events int);

  joined1 := s1 = 'join' and r1::jsonb ->> 'status' = 'joined';
  joined2 := s2 = 'join' and r2::jsonb ->> 'status' = 'joined';
  if (joined1 and s2 <> 'remove' or joined2) and s.profiles <> 1 then
    problem := problem || ' a joined account was lost;';
  end if;
  if s.profiles > 0 and not (joined1 or joined2) then problem := problem || ' a profile nobody was told about;'; end if;
  if s.live <> s.events then problem := problem || ' profile and queued sign_up disagree;'; end if;
  if joined2 and s1 in ('freeze', 'remove') then problem := problem || ' joined a deleted account;'; end if;
  if not p_verified and (joined1 or joined2 and s1 <> 'verify') then problem := problem || ' joined without a confirmed address;'; end if;
  if s1 = 'start' and s2 = 'start' and r1 like '%"invite"%' and r2 like '%"invite"%' then
    problem := problem || ' two emails were authorized;';
  end if;

  perform extensions.dblink_exec('setup', format('delete from auth.users where id = %L', u));
  perform extensions.dblink_exec('setup', format('delete from private.code_sends where email_hash = private.email_hash(%L)', u || '@matrix.example.test'));
  return is(problem, '', format('%s: %s, then %s', case when p_verified then 'verified' else 'unverified' end, s1, s2));
end $$;

select pg_temp.pair(v, s1, s2)
from unnest(array[true, false]) as v,
     unnest(array['join', 'freeze', 'cleanup', 'start', 'sign in', 'verify', 'remove']) as s1,
     unnest(array['join', 'freeze', 'cleanup', 'start', 'sign in', 'verify', 'remove']) as s2;

select is(pg_temp.run('setup', 'select count(*)::text from auth.users where email like ''%@matrix.example.test'''), '0',
  'clean-up removed the test accounts');
select extensions.dblink_disconnect(c) from unnest(array['setup', 'a', 'b']) as c;
select * from finish();
rollback;
