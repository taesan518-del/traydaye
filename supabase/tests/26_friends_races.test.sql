-- Two people acting on each other at the same moment. The sessions commit, so the test uses random
-- IDs and removes what it created. In each case x goes first and holds; y must wait for it.
begin;
select plan(29);
create extension if not exists dblink with schema extensions;
create temp table ctx as select gen_random_uuid() as a, gen_random_uuid() as b;
select extensions.dblink_connect(c, format('host=%s port=%s dbname=%s user=postgres password=postgres',
  host(inet_server_addr()), inet_server_port(), current_database())) from unnest(array['setup', 'x', 'y']) as c;
create function pg_temp.q(c text, s text) returns text language sql as $$ select r from extensions.dblink(c, s) as t(r text) $$;
-- Two fresh members, and a request from a to b if asked for.
create function pg_temp.fresh(p_request boolean default false) returns void language plpgsql as $$
declare v ctx%rowtype;
begin
  delete from ctx where true; insert into ctx values (gen_random_uuid(), gen_random_uuid()) returning * into v;
  perform extensions.dblink_exec('setup', format($f$
    insert into auth.users (id, email, email_confirmed_at, created_at, aud, role)
      select u, u || '@friendrace.example.test', now(), now(), 'authenticated', 'authenticated' from unnest(array[%1$L, %2$L]::uuid[]) u;
    insert into public.profiles (id, first_name, last_name, username) values (%1$L, 'Ana', 'Race', 'r' || left(replace(%1$L, '-', ''), 18)), (%2$L, 'Bo', 'Race', 'r' || left(replace(%2$L, '-', ''), 18));
    insert into public.friendships (requester_id, addressee_id) select %1$L, %2$L where %3$L$f$, v.a, v.b, p_request));
end; $$;
-- x runs its call and stays open; y starts, is seen waiting, then x commits. Both answers.
create function pg_temp.race(p_x uuid, p_x_call text, p_y uuid, p_y_call text, out x text, out waited int, out y text) language plpgsql as $$
begin
  perform extensions.dblink_exec('x', format('set request.jwt.claims = %L', json_build_object('sub', p_x)::text));
  perform extensions.dblink_exec('y', format('set request.jwt.claims = %L', json_build_object('sub', p_y)::text));
  perform extensions.dblink_exec('x', 'begin');
  x := pg_temp.q('x', 'select (' || p_x_call || ')::text');
  perform extensions.dblink_send_query('y', 'select (' || p_y_call || ')::text');
  perform pg_sleep(0.3);
  waited := extensions.dblink_is_busy('y');
  perform extensions.dblink_exec('x', 'commit');
  select r into y from extensions.dblink_get_result('y') as t(r text);
  perform * from extensions.dblink_get_result('y') as t(r text);
end; $$;
create function pg_temp.rows() returns text language sql as $$
  select pg_temp.q('setup', format('select coalesce(string_agg(status::text, '',''), ''none'') from public.friendships where %L in (requester_id, addressee_id)', a)) from ctx $$;

select pg_temp.fresh();
create temp table r as select x.* from ctx, pg_temp.race(a, format('public.send_friend_request(%L)', b), b, format('public.send_friend_request(%L)', a)) x;
select is(waited, 1, 'both ask at once: the second waits') from r;
select is(x || ' ' || y, 'sent received', 'and is told the other has asked') from r;
select is(pg_temp.rows(), 'pending', 'one request, which still needs a yes');
select is(pg_temp.q('y', format('select public.answer_friend_request(%L, true)', a)), 'friends', 'and gets one') from ctx;

select pg_temp.fresh(true); truncate r;
insert into r select x.* from ctx, pg_temp.race(b, format('public.answer_friend_request(%L, true)', a), a, format('public.block_member(%L)', b)) x;
select is(waited, 1, 'accept, then block: the block waits') from r;
select is(x || ' ' || y, 'friends blocked', 'both happen') from r;
select is(pg_temp.rows(), 'none', 'and the block wins');

select pg_temp.fresh(true); truncate r;
insert into r select x.* from ctx, pg_temp.race(a, format('public.block_member(%L)', b), b, format('public.answer_friend_request(%L, true)', a)) x;
select is(waited, 1, 'block, then accept: the accept waits') from r;
select is(x || ' ' || y, 'blocked not_found', 'and finds nobody') from r;
select is(pg_temp.rows(), 'none', 'no friendship');

select pg_temp.fresh(true); truncate r;
insert into r select x.* from ctx, pg_temp.race(a, format('public.cancel_friend_request(%L)', b), b, format('public.answer_friend_request(%L, true)', a)) x;
select is(waited, 1, 'withdraw, then accept: the accept waits') from r;
select is(x || ' ' || y || ' ' || pg_temp.rows(), 'none not_found none', 'and is too late') from r;

select pg_temp.fresh(); truncate r;
insert into r select x.* from ctx, pg_temp.race(a, format('public.block_member(%L)', b), b, format('public.block_member(%L)', a)) x;
select is(waited, 1, 'both block at once: the second waits') from r;
select is(x || ' ' || y, 'blocked not_found', 'and finds nobody') from r;

select pg_temp.fresh(); truncate r;
insert into r select x.* from ctx, pg_temp.race(a, format('public.block_member(%L)', b), b, format('public.report_member(%L, ''other'')', a)) x;
select is(waited, 1, 'block, then report: the report waits') from r;
select is(x || ' ' || y, 'blocked not_found', 'and finds nobody') from r;

select pg_temp.fresh(true); truncate r;
insert into r select x.* from ctx, pg_temp.race(a, format('public.begin_account_deletion(%L)', a), b, format('public.answer_friend_request(%L, true)', a)) x;
select is(waited, 1, 'delete the account, then accept: the accept waits') from r;
select is(y, 'not_found', 'and finds nobody') from r;

select pg_temp.fresh(); truncate r;
insert into r select x.* from ctx, pg_temp.race(b, format('public.send_friend_request(%L)', a), a, format('public.begin_account_deletion(%L)', a)) x;
select is(waited, 1, 'ask, then delete the account: the deletion waits') from r;
select extensions.dblink_exec('setup', format('delete from auth.users where id = %L', a)) from ctx;
select is(pg_temp.q('setup', format('select count(*)::text from public.friendships where %L in (requester_id, addressee_id)', b)), '0', 'and takes the request with it') from ctx;

-- The welcome offer, with b as San for a moment. The setting is put back at the end.
create temp table was as select pg_temp.q('setup', 'select user_id::text from private.welcome_friend') as san;
select pg_temp.fresh(); truncate r;
select extensions.dblink_exec('setup', format('insert into private.welcome_friend (user_id) values (%L) on conflict (only_row) do update set user_id = excluded.user_id', b)) from ctx;
insert into r select x.* from ctx, pg_temp.race(a, format('public.answer_welcome(%L, true)', b), a, format('public.answer_welcome(%L, true)', b)) x;
select is(waited, 1, 'yes tapped twice: the second waits') from r;
select is(x || ' ' || y || ' ' || pg_temp.rows(), 'friends answered accepted', 'one answer, one friendship') from r;
select pg_temp.q('setup', format('delete from public.friendships where requester_id = %L returning 1::text', a)) from ctx;
select extensions.dblink_exec('setup', format('update public.profiles set welcome_answered_at = null where id = %L', a)) from ctx;
truncate r;
insert into r select x.* from ctx, pg_temp.race(b, format('public.block_member(%L)', a), a, format('public.answer_welcome(%L, true)', b)) x;
select is(waited, 1, 'San blocks, then yes: the yes waits') from r;
select is(x || ' ' || y || ' ' || pg_temp.rows(), 'blocked not_found none', 'and makes nothing') from r;

-- Reports counted while their account goes, and somebody still reporting it.
select pg_temp.fresh(); truncate r;
insert into r select x.* from ctx, pg_temp.race(a, format('public.report_member(%L, ''harassment'')', b), b, format('public.begin_account_deletion(%L)', b)) x;
select is(waited, 1, 'report, then delete the account: the deletion waits') from r;
create temp table tally as select coalesce(pg_temp.q('setup', $$select total::text from public.report_reasons where reason = 'harassment'$$), '0')::int as n;
select extensions.dblink_exec('setup', format('delete from auth.users where id = %L', b)) from ctx;
select is(pg_temp.q('setup', $$select total::text from public.report_reasons where reason = 'harassment'$$)::int, n + 1, 'and the report is counted') from tally;
select extensions.dblink_exec('setup', case when n = 0 then $$delete from public.report_reasons where reason = 'harassment'$$ else format($$update public.report_reasons set total = %s where reason = 'harassment'$$, n) end) from tally;

select extensions.dblink_exec('setup', format('insert into private.welcome_friend (user_id) values (%L) on conflict (only_row) do update set user_id = excluded.user_id', san)) from was where san is not null;
select extensions.dblink_exec('setup', $$delete from auth.users where email like '%@friendrace.example.test'$$);
select is(pg_temp.q('setup', $$select count(*)::text from auth.users where email like '%@friendrace.example.test'$$), '0', 'the test cleans up after itself');
select is(pg_temp.q('setup', 'select user_id::text from private.welcome_friend'), san, 'and leaves San''s setting as it was') from was;
select is((select count(*)::int from pg_locks where locktype = 'advisory' and pid in (select pid from pg_stat_activity where application_name = 'dblink')), 0, 'and holds no locks');
select extensions.dblink_disconnect(c) from unnest(array['setup', 'x', 'y']) as c;
select * from finish();
rollback;
