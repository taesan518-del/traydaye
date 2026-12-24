-- profiles: only the owner can read and edit their profile; signed-out clients read nothing.
begin;
select plan(28);

-- Start from empty tables so local data (e.g. from Maestro runs) can't affect counts.
-- Everything here is rolled back at the end.
delete from public.analytics_delivery;
delete from auth.users;

-- Fixtures (as postgres, which bypasses RLS).
insert into auth.users (id, email, email_confirmed_at, aud, role)
values
  ('00000000-0000-0000-0000-0000000000a1', 'owner@example.test', now(), 'authenticated', 'authenticated'),
  ('00000000-0000-0000-0000-0000000000b2', 'stranger@example.test', now(), 'authenticated', 'authenticated');

insert into public.profiles (id, first_name, friend_code)
values
  ('00000000-0000-0000-0000-0000000000a1', 'Alex', 'AAAA2222'),
  ('00000000-0000-0000-0000-0000000000b2', 'Bea', 'BBBB3333');

select ok(
  (select relrowsecurity from pg_class where oid = 'public.profiles'::regclass),
  'RLS is enabled on profiles'
);

-- Signed out ------------------------------------------------------------------
set local role anon;
set local request.jwt.claims to '{"role":"anon"}';

select throws_ok(
  'select * from public.profiles',
  '42501', null,
  'a signed-out client cannot read profiles'
);
select throws_ok(
  'select username from public.profiles',
  '42501', null,
  'or usernames'
);
select throws_ok(
  $$update public.profiles set outfit = '{}'::jsonb$$,
  '42501', null,
  'a signed-out client cannot update profiles'
);
select throws_ok(
  $$insert into public.profiles (id, first_name, friend_code)
    values ('00000000-0000-0000-0000-0000000000c3', 'Cal', 'CCCC4444')$$,
  '42501', null,
  'a signed-out client cannot insert profiles'
);
select throws_ok(
  'delete from public.profiles',
  '42501', null,
  'a signed-out client cannot delete profiles'
);

reset role;

-- Owner -----------------------------------------------------------------------
set local role authenticated;
set local request.jwt.claims to '{"sub":"00000000-0000-0000-0000-0000000000a1","role":"authenticated"}';

select is(
  (select count(*)::int from public.profiles),
  1,
  'the owner sees exactly one profile'
);
select is(
  (select first_name from public.profiles where id = '00000000-0000-0000-0000-0000000000a1'),
  'Alex',
  'the owner reads their own profile in full'
);
select is(
  (select friend_code from public.profiles where id = '00000000-0000-0000-0000-0000000000a1'),
  'AAAA2222',
  'the owner reads their own friend code'
);
select is(
  (select count(*)::int from public.profiles where id = '00000000-0000-0000-0000-0000000000b2'),
  0,
  'the owner cannot read another member''s profile'
);

with u as (
     update public.profiles set outfit = '{}'::jsonb
     where id = '00000000-0000-0000-0000-0000000000a1'
     returning 1)
select is(count(*)::int, 1, 'the owner can edit their own outfit') from u;
with u as (
     update public.profiles set outfit = '{}'::jsonb
     where id = '00000000-0000-0000-0000-0000000000b2'
     returning 1)
select is(count(*)::int, 0, 'the owner cannot edit another member''s profile') from u;
select throws_ok(
  $$update public.profiles set outfit = '{"head":"not-an-item"}'::jsonb
    where id = '00000000-0000-0000-0000-0000000000a1'$$,
  '23514', null,
  'an outfit with unknown items is rejected'
);
select throws_ok(
  $$update public.profiles set first_name = 'Mallory'
    where id = '00000000-0000-0000-0000-0000000000a1'$$,
  '42501', null,
  'the owner cannot change their first name'
);
select throws_ok(
  $$update public.profiles set username = 'mallory'
    where id = '00000000-0000-0000-0000-0000000000a1'$$,
  '42501', null,
  'or their username'
);
select throws_ok(
  $$update public.profiles set last_name = 'Mallory'
    where id = '00000000-0000-0000-0000-0000000000a1'$$,
  '42501', null,
  'or their last name'
);
select throws_ok(
  $$update public.profiles set friend_code = 'ZZZZ9999'
    where id = '00000000-0000-0000-0000-0000000000a1'$$,
  '42501', null,
  'the owner cannot change their friend code'
);
select throws_ok(
  $$update public.profiles set deleting_at = null
    where id = '00000000-0000-0000-0000-0000000000a1'$$,
  '42501', null,
  'the owner cannot change deleting_at'
);
select throws_ok(
  $$update public.profiles set id = '00000000-0000-0000-0000-0000000000c3'
    where id = '00000000-0000-0000-0000-0000000000a1'$$,
  '42501', null,
  'the owner cannot change their profile ID'
);
select throws_ok(
  $$insert into public.profiles (id, first_name, friend_code)
    values ('00000000-0000-0000-0000-0000000000a1', 'Alex', 'DDDD5555')$$,
  '42501', null,
  'a member cannot create a profile directly'
);
select throws_ok(
  $$delete from public.profiles where id = '00000000-0000-0000-0000-0000000000a1'$$,
  '42501', null,
  'a member cannot delete their profile directly'
);

reset role;

-- Another member (non-friend) --------------------------------------------------
set local role authenticated;
set local request.jwt.claims to '{"sub":"00000000-0000-0000-0000-0000000000b2","role":"authenticated"}';

select is(
  (select count(*)::int from public.profiles where id = '00000000-0000-0000-0000-0000000000a1'),
  0,
  'a non-friend cannot read the owner''s profile'
);
select is(
  (select count(*)::int from public.profiles where first_name = 'Alex' or username is not null),
  0,
  'or find it by name or username'
);
with u as (
     update public.profiles set outfit = '{}'::jsonb
     where id = '00000000-0000-0000-0000-0000000000a1'
     returning 1)
select is(count(*)::int, 0, 'a non-friend cannot edit the owner''s profile') from u;

reset role;

-- An authenticated user with no profile (joining not finished) --------------
insert into auth.users (id, email, email_confirmed_at, aud, role)
values ('00000000-0000-0000-0000-0000000000c3', 'pending@example.test', now(), 'authenticated', 'authenticated');

set local role authenticated;
set local request.jwt.claims to '{"sub":"00000000-0000-0000-0000-0000000000c3","role":"authenticated"}';

select is(
  (select count(*)::int from public.profiles),
  0,
  'a signed-in user without a profile reads nothing'
);

reset role;

-- A frozen account (deletion in progress) -------------------------------------
update public.profiles set deleting_at = now()
where id = '00000000-0000-0000-0000-0000000000a1';

set local role authenticated;
set local request.jwt.claims to '{"sub":"00000000-0000-0000-0000-0000000000a1","role":"authenticated"}';

select is(
  (select count(*)::int from public.profiles),
  0,
  'an account being deleted can no longer read its profile'
);
with u as (
     update public.profiles set outfit = '{}'::jsonb
     where id = '00000000-0000-0000-0000-0000000000a1'
     returning 1)
select is(count(*)::int, 0, 'an account being deleted can no longer edit its profile') from u;

reset role;

select is(
  (select count(*)::int from public.profiles where id = '00000000-0000-0000-0000-0000000000a1'),
  1,
  'the frozen profile still exists for the deletion service'
);

select * from finish();
rollback;
