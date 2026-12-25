-- Code emails: 6 an hour for one address, and 150 requests an hour for one network.
begin;
select plan(52);
delete from auth.users;
delete from private.code_sends;
delete from private.code_limits;
insert into auth.users (id, email, email_confirmed_at, aud, role) values
  ('00000000-0000-0000-0000-0000000000a1', 'member@limits.example.test', now(), 'authenticated', 'authenticated');
create function pg_temp.start(p_email text, p_network text default 'class') returns text language sql as
  $$ select public.prepare_signup(p_email, p_network) ->> 'send' $$;
-- Lets the minute between two emails to one address pass.
create function pg_temp.minute() returns void language sql as
  $$ update private.code_sends set reserved_at = reserved_at - interval '61 seconds' $$;
create function pg_temp.used(p_kind text) returns int language sql as
  $$ select coalesce(sum(used), 0)::int from private.code_limits where kind = p_kind $$;

-- Access -------------------------------------------------------------------------------------------
select ok((select relrowsecurity from pg_class where oid = 'private.code_limits'::regclass), 'RLS is enabled on code_limits');
set local role anon;
select throws_ok('select * from private.code_limits', '42501', null, 'signed out: cannot read the counts');
select throws_ok($$select public.prepare_signup('x@example.test', 'n')$$, '42501', null, 'or start a sign-up directly');
reset role;
set local role authenticated;
select throws_ok('select * from private.code_limits', '42501', null, 'a member: cannot read the counts');
select throws_ok($$select public.prepare_signup('x@example.test', 'n')$$, '42501', null, 'or start a sign-up directly');
select throws_ok($$select public.release_signup_send(gen_random_uuid())$$, '42501', null, 'or take an email off a count');
reset role;
set local role service_role;
select throws_ok('select * from private.code_limits', '42501', null, 'not even the server functions read the table');
reset role;

-- One address --------------------------------------------------------------------------------------
create temp table six as select n, null::text as answer from generate_series(1, 6) n;
do $$ declare i int; begin
  for i in 1..6 loop
    update six set answer = pg_temp.start('New@limits.example.test', 'network ' || i) where n = i;
    perform pg_temp.minute();
  end loop;
end $$;
select is((select string_agg(answer, ' ' order by n) from six), 'invite invite invite invite invite invite', 'an address can be sent six codes in an hour');
select is(pg_temp.start(' new@LIMITS.example.test', 'another'), 'address_limit', 'but not a seventh, whatever its case or network');
select is((select count(*)::int from private.code_limits where subject = 'another'), 0, 'a refusal is not counted');
select is(pg_temp.start('other@limits.example.test'), 'invite', 'other addresses are not held up');
select is((select count(*)::int from private.code_limits l where l::text like '%example%'), 0, 'no address is kept, only its hash');
update private.code_limits set window_start = window_start - interval '1 hour';
select is(pg_temp.start('new@limits.example.test'), 'invite', 'an hour after the first, codes can go out again');
select is((select used from private.code_limits where subject = encode(private.email_hash('new@limits.example.test'), 'hex')), 1, 'and counting starts again');
select is(pg_temp.start('new@limits.example.test'), 'none', 'asking twice in a minute still sends nothing');
select is((select used from private.code_limits where subject = encode(private.email_hash('new@limits.example.test'), 'hex')), 1, 'and does not count');

-- An email that never went ------------------------------------------------------------------------
delete from private.code_sends;
delete from private.code_limits;
create temp table send as select public.prepare_signup('gone@limits.example.test', 'class') as r;
select is(pg_temp.used('address') || ' ' || pg_temp.used('network'), '1 1', 'an email counts for its address and its network');
select public.release_signup_send(gen_random_uuid());
select is(pg_temp.used('address') || ' ' || pg_temp.used('network'), '1 1', 'some other attempt takes nothing off');
select public.release_signup_send((r ->> 'send_id')::uuid) from send;
select is(pg_temp.used('address') || ' ' || pg_temp.used('network'), '0 1', 'one that failed is taken off its address');
select public.release_signup_send((r ->> 'send_id')::uuid) from send;
select is(pg_temp.used('address') || ' ' || pg_temp.used('network'), '0 1', 'once');
select is(public.prepare_signup('gone@limits.example.test', 'class') ->> 'send', 'invite', 'trying again is allowed at once');
select is(pg_temp.used('address') || ' ' || pg_temp.used('network'), '1 1', 'and its network has not been charged twice');
delete from private.code_sends;
delete from private.code_limits;
truncate send;
insert into send select public.prepare_signup('gone@limits.example.test', 'class');
update private.code_limits set window_start = clock_timestamp() + interval '1 second';
select public.release_signup_send((r ->> 'send_id')::uuid) from send;
select is(pg_temp.used('address') || ' ' || pg_temp.used('network'), '1 1', 'and never off a later hour');

-- One network -------------------------------------------------------------------------------------
delete from private.code_sends;
delete from private.code_limits;
select is((select count(*)::int from generate_series(1, 100) n where pg_temp.start('student' || n || '@limits.example.test') = 'invite'), 100,
  'a class of 100 can all join from one network at once');
insert into auth.users (id, email, email_confirmed_at, aud, role)
select gen_random_uuid(), 'old' || n || '@limits.example.test', now(), 'authenticated', 'authenticated' from generate_series(1, 48) n;
select is((select count(*)::int from generate_series(1, 48) n where pg_temp.start('old' || n || '@limits.example.test') = 'client')
  + (pg_temp.start('member@limits.example.test') = 'client')::int, 49, 'with room for 49 members signing in');
select is(pg_temp.used('network'), 149, 'which counts too, so accounts cannot be looked up in bulk');
select is(pg_temp.start('last@limits.example.test'), 'invite', 'request 150 is answered');
select is(pg_temp.start('more@limits.example.test'), 'network_limit', 'request 151 is not');
insert into auth.users (id, email, email_confirmed_at, aud, role) values (gen_random_uuid(), 'late@limits.example.test', now(), 'authenticated', 'authenticated');
select is(pg_temp.start('late@limits.example.test'), 'network_limit', 'and the answer is the same for a member');
select is(pg_temp.start('member@limits.example.test'), 'client', 'a member the network has asked about already can still try again');
select is(pg_temp.start('last@limits.example.test'), 'none', 'someone just sent a code still goes on to enter it');
select is(pg_temp.start('more@limits.example.test', 'home'), 'invite', 'another network is not held up');
select is(pg_temp.start('unknown@limits.example.test', null), 'invite', 'a request from an unknown network is answered');
select is(pg_temp.start('unknown2@limits.example.test', ''), 'invite', 'so is another');
select is((select used from private.code_limits where kind = 'network' and subject = 'unknown'), 2, 'and they share one count');
update private.code_limits set window_start = window_start - interval '1 hour';
select is(pg_temp.start('more2@limits.example.test'), 'invite', 'after an hour the network can ask again');

-- A class of returning members, some of whom Auth refuses and who keep trying -------------------------
delete from private.code_sends;
delete from private.code_limits;
insert into auth.users (id, email, email_confirmed_at, aud, role)
select gen_random_uuid(), 'back' || n || '@limits.example.test', now(), 'authenticated', 'authenticated' from generate_series(1, 100) n;
create temp table tries (try int, answer text);
do $$ begin
  -- One round after another: a plain join would ask once for each member and reuse the answer.
  for i in 1..5 loop
    insert into tries select i, pg_temp.start('back' || n || '@limits.example.test') from generate_series(1, 100) n;
  end loop;
end $$;
select is((select count(*)::int from tries where answer = 'client'), 500,
  'a class of 100 members can each try five times');
select is(pg_temp.used('network'), 100, 'and each counts once');
select is(pg_temp.start('back1@limits.example.test', 'home'), 'client', 'on another network they are answered');
select is((select used from private.code_limits where kind = 'network' and subject = 'home'), 1, 'and counted there');
update private.code_limits set window_start = window_start - interval '1 hour';
select is(pg_temp.start('back1@limits.example.test'), 'client', 'an hour later they are answered');
select is((select used from private.code_limits where kind = 'network' and subject = 'class'), 1, 'and counted again');

-- A mixed class: 30 members and 69 new people, whose emails are slow, so all of them keep asking --------
delete from private.code_sends;
delete from private.code_limits;
truncate tries;
do $$ begin
  for i in 1..4 loop
    insert into tries select i, pg_temp.start('back' || n || '@limits.example.test') from generate_series(1, 30) n;
    insert into tries select i, pg_temp.start('fresh' || n || '@limits.example.test') from generate_series(1, 69) n;
    perform pg_temp.minute();
  end loop;
end $$;
select is((select string_agg(answer || ' ' || n, ', ' order by answer) from (select answer, count(*) n from tries group by answer) a),
  'client 120, invite 276', 'everyone in a mixed class can ask four times');
select is(pg_temp.used('network'), 99, 'and counts once');
select is(pg_temp.start('hundredth@limits.example.test'), 'invite', 'so the last to arrive is sent a code too');
select is(pg_temp.start('fresh1@limits.example.test', 'home'), 'invite', 'moving to another network works');

-- Forgetting --------------------------------------------------------------------------------------
delete from private.code_sends;
delete from private.code_limits;
insert into private.code_limits (kind, subject, window_start, used)
  values ('address', encode(private.email_hash('member@limits.example.test'), 'hex'), now(), 6),
    ('counted', encode(private.email_hash('member@limits.example.test'), 'hex') || ':class', now(), 1), ('address', 'someone else', now(), 1);
select public.begin_account_deletion('00000000-0000-0000-0000-0000000000a1');
select results_eq('select subject from private.code_limits', $$values ('someone else')$$, 'deleting an account forgets its address''s count, and no other');
delete from private.code_limits;
select pg_temp.start('a@limits.example.test');
select private.cleanup_accounts();
select is((select count(*)::int from private.code_limits), 3, 'the cleaner keeps counts for their hour');
update private.code_limits set window_start = window_start - interval '1 hour';
select private.cleanup_accounts();
select is((select count(*)::int from private.code_limits), 0, 'and then removes them');

-- The counts are kept in a table with these columns and no others.
select is((select string_agg(attname, ' ' order by attnum) from pg_attribute where attrelid = 'private.code_limits'::regclass and attnum > 0 and not attisdropped),
  'kind subject window_start used', 'nothing else is kept');
select throws_ok($$insert into private.code_limits values ('name', 'x', now(), 1)$$, '23514', null, 'nothing but addresses and networks is counted');
select throws_ok($$select public.prepare_signup(null, 'class')$$, 'P0001', null, 'an address is still required');
select * from finish();
rollback;
