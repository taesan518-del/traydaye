-- Open sign-up: a confirmed email, a first and last name and a username nobody else has.
begin;
select plan(47);
delete from auth.users;
insert into auth.users (id, email, email_confirmed_at, aud, role) values
  ('00000000-0000-0000-0000-0000000000a1', 'one@join.example.test', now(), 'authenticated', 'authenticated'),
  ('00000000-0000-0000-0000-0000000000b2', 'two@join.example.test', now(), 'authenticated', 'authenticated'),
  ('00000000-0000-0000-0000-0000000000c3', 'unverified@join.example.test', null, 'authenticated', 'authenticated'),
  ('00000000-0000-0000-0000-0000000000d4', 'invited@join.example.test', now(), 'authenticated', 'authenticated'),
  ('00000000-0000-0000-0000-0000000000e5', 'nobody@join.example.test', now(), 'authenticated', 'authenticated');
\set a '00000000-0000-0000-0000-0000000000a1'
\set b '00000000-0000-0000-0000-0000000000b2'
\set d '00000000-0000-0000-0000-0000000000d4'
\set e '00000000-0000-0000-0000-0000000000e5'
create function pg_temp.join(p_user uuid, p_first text, p_last text, p_username text, p_version text default '1.0.0', p_platform text default 'ios')
returns text language sql as $$
  select public.join_traydaye(p_user, p_first, p_last, p_username, p_version, p_platform) ->> 'status' $$;

-- Clients can't call it --------------------------------------------------------------------------
set local role anon;
select throws_ok($$select public.join_traydaye('00000000-0000-0000-0000-0000000000a1', 'A', 'B', 'abc', '1.0.0', 'ios')$$, '42501', null,
  'a signed-out client cannot create a profile');
select throws_ok($$select public.prepare_signup('x@example.test')$$, '42501', null, 'or start a sign-up directly');
reset role;
set local role authenticated;
select throws_ok($$select public.join_traydaye('00000000-0000-0000-0000-0000000000a1', 'A', 'B', 'abc', '1.0.0', 'ios')$$, '42501', null,
  'nor can a signed-in one');
select throws_ok($$select public.prepare_signup('x@example.test')$$, '42501', null, 'or start a sign-up directly');
select throws_ok('select * from private.code_sends', '42501', null, 'or read who was sent a code');
reset role;

-- What is refused, and that a refusal creates nothing ---------------------------------------------
select is(pg_temp.join(:'e', x.first, x.last, x.username), x.status, x.why) from (values
  (null, 'Lee', 'minalee', 'invalid_name', 'no first name'),
  ('Mina', null, 'minalee', 'invalid_name', 'no last name'),
  ('Mina', '  ', 'minalee', 'invalid_name', 'a blank last name'),
  ('Mina', 'L33', 'minalee', 'invalid_name', 'a name with digits'),
  ('Mina', '-Lee', 'minalee', 'invalid_name', 'a name that starts with a hyphen'),
  ('Mina', repeat('a', 31), 'minalee', 'invalid_name', 'a name of 31 letters'),
  ('Mina', E'Lee\u200B', 'minalee', 'invalid_name', 'a name with an invisible character'),
  ('Mina', 'Lee', null, 'invalid_username', 'no username'),
  ('Mina', 'Lee', 'mi', 'invalid_username', 'a username of 2 characters'),
  ('Mina', 'Lee', repeat('m', 21), 'invalid_username', 'a username of 21 characters'),
  ('Mina', 'Lee', 'mina lee', 'invalid_username', 'a username with a space'),
  ('Mina', 'Lee', 'mína', 'invalid_username', 'a username with an accent'),
  ('Mina', 'Lee', 'mina.lee', 'invalid_username', 'a username with a dot')
) as x (first, last, username, status, why);
select is(pg_temp.join(:'e', 'Mina', 'Lee', 'minalee', '0.0.1'), 'invalid_client', 'an unknown build');
select is(pg_temp.join('00000000-0000-0000-0000-0000000000c3', 'Mina', 'Lee', 'minalee'), 'email_unverified', 'an address nobody has confirmed');
select is(pg_temp.join('00000000-0000-0000-0000-00000000dead', 'Mina', 'Lee', 'minalee'), 'email_unverified', 'an account that is gone');
select is(pg_temp.join(null, 'Mina', 'Lee', 'minalee'), 'email_unverified', 'nobody at all');
select is((select count(*)::int from public.profiles) + (select count(*)::int from public.analytics_delivery), 0, 'none of them created anything');

-- Joining ------------------------------------------------------------------------------------------
select is(pg_temp.join(:'a', '  Mary-Jane ', E'O\u2019Brien   Smith', ' Mina_Lee9 '), 'joined', 'a new member joins');
select is((select first_name || '|' || last_name || '|' || username from public.profiles where id = :'a'), 'Mary-Jane|O''Brien Smith|mina_lee9',
  'names are tidied and the username is kept in lower case');
select is((select count(*)::int from public.analytics_delivery where actor_id = :'a' and event = 'sign_up'), 1, 'with one sign_up event');
select results_eq(format('select app_version::text, platform::text, delivered_at is null from public.analytics_delivery where actor_id = %L', :'a'), $$values ('1.0.0', 'ios', true)$$,
  'which names the build and platform and is still to be delivered');
select is((select outfit from public.profiles where id = :'a'), '{}'::jsonb, 'and the default outfit');
select is(pg_temp.join(:'a', 'Other', 'Name', 'other_name'), 'already_member', 'joining again changes nothing');
select is((select username from public.profiles where id = :'a'), 'mina_lee9', 'not even the username');
select is(pg_temp.join(:'b', 'Zoë', 'Nguyễn', 'MINA_lee9'), 'username_taken', 'a taken username is refused, whatever its case');
select is((select count(*)::int from public.profiles where id = :'b') + (select count(*)::int from public.analytics_delivery where actor_id = :'b'), 0,
  'and creates nothing');
select is(pg_temp.join(:'b', E'Zoe\u0308', 'Nguyễn', 'zoe'), 'joined', 'the same person can pick another');
select is((select first_name from public.profiles where id = :'b'), 'Zoë', 'an accent typed as two characters is stored as one');
select is(pg_temp.join(:'e', 'Zoë', 'Nguyễn', 'zoe2'), 'joined', 'two members can have the same name');

-- Someone who joined with an invite has a first name only -------------------------------------------
insert into public.profiles (id, first_name) values (:'d', 'Ivy');
set local role authenticated;
set local request.jwt.claims to '{"sub":"00000000-0000-0000-0000-0000000000d4","role":"authenticated"}';
select results_eq('select first_name, last_name, username from public.profiles', $$values ('Ivy', null::text, null::text)$$, 'they read their own unfinished profile');
select throws_ok($$update public.profiles set username = 'ivy' where id = '00000000-0000-0000-0000-0000000000d4'$$, '42501', null,
  'but cannot write the username directly');
reset role;
select is(pg_temp.join(:'d', 'Ivy', 'Tan', 'zoe'), 'username_taken', 'a taken username is refused for them too');
select is((select username from public.profiles where id = :'d'), null, 'and changes nothing');
select is(pg_temp.join(:'d', 'Ivana', 'T4n', 'ivy'), 'invalid_name', 'a last name is still checked');
select is(pg_temp.join(:'d', 'Ivana', 'Tan', 'ivy'), 'joined', 'they add their last name and username');
select is((select first_name || ' ' || last_name || ' ' || username from public.profiles where id = :'d'), 'Ivy Tan ivy',
  'and keep the first name they had, whatever was sent');
select is((select count(*)::int from public.analytics_delivery where actor_id = :'d'), 0, 'without a second sign_up');

-- The table itself ---------------------------------------------------------------------------------
select throws_ok(format('update public.profiles set username = %L where id = %L', x.v, :'d'), '23514', null, x.why) from (values
  ('Ivy', 'a username in capitals cannot be stored'), ('iv', 'nor one that is too short'), (null, 'nor a last name without a username')) as x (v, why);
select throws_ok(format($$update public.profiles set last_name = ' Tan' where id = %L$$, :'d'), '23514', null, 'nor a name that starts with a space');
select * from finish();
rollback;
