-- Codex re-review, findings 1, 2 and 4: every ordered pair of steps on the same account and
-- invite. For each pair, one real session runs the first step and holds its transaction open, a
-- second session starts the other step, then the first commits. Whatever the pair, afterwards:
--   - neither step fails with a database error (a deadlock would show up here)
--   - someone told they joined still has their profile and invite, unless their owner's deletion
--     came after, and exactly one queued sign_up if they are live
--   - a used invite always belongs to a profile, and an unused one was not consumed
--   - a preview that ran after the account was frozen or removed carries no name
--   - at most one invite email is authorized per address, and the invite has at most one
--     unverified account
-- Accounts are 61 minutes old, so cleanup is always a threat. Verified and unverified accounts
-- are both tried: 2 x 10 x 10 pairs.
begin;
select plan(201);
create extension if not exists dblink with schema extensions;

create function pg_temp.run(p_conn text, p_sql text) returns text language sql as $$
  select r from extensions.dblink(p_conn, p_sql) as t(r text);
$$;
select extensions.dblink_connect(c, format('host=%s port=%s dbname=%s user=postgres password=postgres',
  host(inet_server_addr()), inet_server_port(), current_database()))
from unnest(array['setup', 'a', 'b']) as c;

create function pg_temp.step(p_step text, u uuid, code text) returns text language sql as $$
  select case p_step
    when 'preview' then format('select public.preview_invite_for(''matrix'', %L, %L)::text', u, code)
    when 'join' then format('select public.redeem_invite(%L, %L, ''1.0.0'', ''ios'')::text', u, code)
    when 'freeze' then format('select public.begin_account_deletion(%L)::text', u)
    when 'cleanup' then 'select private.cleanup_accounts()::text'
    when 'start' then format('select public.prepare_signup(''matrix'', %L, %L)::text', code, u || '@matrix.example.test')
    when 'start other' then format('select public.prepare_signup(''matrix'', %L, %L)::text', code, 'x' || u || '@matrix.example.test')
    when 'bind' then format('select public.bind_signup(%L, %L)::text', code, u)
    -- What Supabase Auth and San's dashboard do directly:
    when 'verify' then format('with v as (update auth.users set email_confirmed_at = coalesce(email_confirmed_at, now()), last_sign_in_at = now() where id = %L returning 1) select count(*)::text from v', u)
    when 'remove' then format('with d as (delete from auth.users where id = %L returning 1) select count(*)::text from d', u)
    when 'revoke' then format('with d as (delete from public.cohort_invites where code = %L and used_by is null returning 1) select count(*)::text from d', code)
  end;
$$;

create function pg_temp.pair(p_verified boolean, s1 text, s2 text) returns text language plpgsql as $$
declare
  u uuid := gen_random_uuid();
  code text;
  r1 text; r2 text; err text; problem text := '';
  s record;
begin
  code := pg_temp.run('setup', 'select private.issue_invite(''Matrix'', now() + interval ''1 hour'')');
  if not p_verified then
    -- Pending on the invite, with the last email sent long enough ago to be sent again.
    perform pg_temp.run('setup', pg_temp.step('start', u, code));
    perform extensions.dblink_exec('setup', format(
      'update private.code_sends set reserved_at = now() - interval ''61 minutes'' where email_hash = private.email_hash(%L)',
      u || '@matrix.example.test'));
  end if;
  perform extensions.dblink_exec('setup', format(
    'insert into auth.users (id, email, email_confirmed_at, created_at, aud, role) values (%L, %L, %s, now() - interval ''61 minutes'', ''authenticated'', ''authenticated'')',
    u, u || '@matrix.example.test', case when p_verified then 'now()' else 'null' end));

  perform extensions.dblink_exec('a', 'begin');
  r1 := pg_temp.run('a', pg_temp.step(s1, u, code));
  perform extensions.dblink_send_query('b', pg_temp.step(s2, u, code));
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
    select (select count(*) from auth.users where id = %1$L),
           (select count(*) from public.profiles where id = %1$L),
           (select count(*) from public.profiles where id = %1$L and deleting_at is null),
           (select count(*) from public.analytics_delivery where actor_id = %1$L),
           (select count(*) from public.cohort_invites where code = %2$L and used_by = %1$L),
           (select count(*) from auth.users where email like '%%' || %1$L || '%%' and email_confirmed_at is null)
  $q$, u, code)) as t(users int, profiles int, live int, events int, used int, unverified int);

  if (s1 = 'join' and r1::jsonb ->> 'status' = 'redeemed' and s2 <> 'remove'
      or s2 = 'join' and r2::jsonb ->> 'status' = 'redeemed') and s.profiles <> 1 then
    problem := problem || ' a joined account was lost;';
  end if;
  if s.profiles <> s.used then problem := problem || ' profile and used invite disagree;'; end if;
  if s.live <> s.events then problem := problem || ' profile and queued sign_up disagree;'; end if;
  if s2 = 'preview' and r2 like '%display_name%' and (s1 = 'freeze' or s.users = 0) then
    problem := problem || ' a name was shown for a frozen or removed account;';
  end if;
  if s1 = 'start' and s2 = 'start' and r1 like '%"invite"%' and r2 like '%"invite"%' then
    problem := problem || ' two emails were authorized;';
  end if;
  if s.unverified > 1 then problem := problem || ' two unverified accounts;'; end if;

  perform extensions.dblink_exec('setup', format('delete from auth.users where id = %L', u));
  perform extensions.dblink_exec('setup', format('delete from public.cohort_invites where code = %L', code));
  perform extensions.dblink_exec('setup', 'delete from private.invite_failures where client_key = ''matrix''');
  return is(problem, '', format('%s: %s, then %s', case when p_verified then 'verified' else 'unverified' end, s1, s2));
end $$;

select pg_temp.pair(v, s1, s2)
from unnest(array[true, false]) as v,
     unnest(array['preview', 'join', 'freeze', 'cleanup', 'start', 'start other', 'bind', 'verify', 'remove', 'revoke']) as s1,
     unnest(array['preview', 'join', 'freeze', 'cleanup', 'start', 'start other', 'bind', 'verify', 'remove', 'revoke']) as s2;

select is(pg_temp.run('setup', 'select count(*)::text from auth.users where email like ''%@matrix.example.test'''), '0',
  'clean-up removed the test accounts');
select extensions.dblink_disconnect(c) from unnest(array['setup', 'a', 'b']) as c;
select * from finish();
rollback;
