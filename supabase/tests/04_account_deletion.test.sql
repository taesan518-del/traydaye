-- Account deletion freeze, cascades and cleanup of incomplete accounts.
begin;
select plan(14);

-- Start from empty tables so local data (e.g. from Maestro runs) can't affect counts.
-- Everything here is rolled back at the end.
delete from public.analytics_delivery;
delete from public.cohort_invites;
delete from private.invite_failures;
delete from auth.users;

insert into auth.users (id, email, email_confirmed_at, aud, role, created_at)
values
  ('00000000-0000-0000-0000-0000000000a1', 'leaving@example.test', now(), 'authenticated', 'authenticated', now() - interval '2 days'),
  ('00000000-0000-0000-0000-0000000000b2', 'staying@example.test', now(), 'authenticated', 'authenticated', now() - interval '2 days'),
  ('00000000-0000-0000-0000-0000000000c3', 'abandoned@example.test', now(), 'authenticated', 'authenticated', now() - interval '2 hours'),
  ('00000000-0000-0000-0000-0000000000d4', 'midway@example.test', now(), 'authenticated', 'authenticated', now() - interval '5 minutes'),
  ('00000000-0000-0000-0000-0000000000e5', 'stalled@example.test', now(), 'authenticated', 'authenticated', now() - interval '2 days');

insert into public.profiles (id, display_name, friend_code, deleting_at)
values
  ('00000000-0000-0000-0000-0000000000a1', 'Lee', 'AAAA2222', null),
  ('00000000-0000-0000-0000-0000000000b2', 'Bea', 'BBBB3333', null),
  ('00000000-0000-0000-0000-0000000000e5', 'Eli', 'EEEE5555', now() - interval '2 hours');

insert into public.cohort_invites (code, display_name, expires_at, used_by, used_at)
values ('ABCDE23456', 'Lee', now() + interval '7 days', '00000000-0000-0000-0000-0000000000a1', now());

insert into public.analytics_delivery (actor_id, event, app_version, platform, delivered_at)
values
  ('00000000-0000-0000-0000-0000000000a1', 'sign_up', '1.0.0', 'ios', null),
  ('00000000-0000-0000-0000-0000000000b2', 'sign_up', '1.0.0', 'ios', null);

-- Freeze ---------------------------------------------------------------------------
set local role service_role;
select lives_ok(
  $$select public.begin_account_deletion('00000000-0000-0000-0000-0000000000a1')$$,
  'the deletion service can freeze an account');
reset role;

select isnt(
  (select deleting_at from public.profiles where id = '00000000-0000-0000-0000-0000000000a1'),
  null, 'the frozen profile has deleting_at set');
select is(
  (select count(*)::int from public.analytics_delivery where actor_id = '00000000-0000-0000-0000-0000000000a1'),
  0, 'pending analytics for the account are cancelled');
select is(
  (select count(*)::int from public.analytics_delivery where actor_id = '00000000-0000-0000-0000-0000000000b2'),
  1, 'other members'' analytics are untouched');

set local role authenticated;
set local request.jwt.claims to '{"sub":"00000000-0000-0000-0000-0000000000a1","role":"authenticated"}';
select is((select count(*)::int from public.profiles), 0,
  'a frozen account reads nothing even with an unexpired token');
reset role;

-- Removing the Auth user cascades ---------------------------------------------------------
delete from auth.users where id = '00000000-0000-0000-0000-0000000000a1';
select is(
  (select count(*)::int from public.profiles where id = '00000000-0000-0000-0000-0000000000a1'),
  0, 'removing the Auth user removes the profile');
select is(
  (select count(*)::int from public.cohort_invites where code = 'ABCDE23456'),
  0, 'removing the Auth user removes the used invite');

-- After deletion, the same person needs a new invite ----------------------------------------
insert into auth.users (id, email, email_confirmed_at, aud, role)
values ('00000000-0000-0000-0000-0000000000f6', 'leaving@example.test', now(), 'authenticated', 'authenticated');
set local role service_role;
select is(
  public.redeem_invite('00000000-0000-0000-0000-0000000000f6', 'ABCDE23456', '1.0.0', 'ios') ->> 'status',
  'invalid_invite', 'a deleted member''s old invite code cannot be used again');
reset role;

-- Cleanup ----------------------------------------------------------------------------------
select is(private.cleanup_accounts(), 2,
  'cleanup removes one abandoned sign-up and one stalled deletion');
select is(
  (select count(*)::int from auth.users where id = '00000000-0000-0000-0000-0000000000c3'),
  0, 'an Auth user with no profile after an hour is removed');
select is(
  (select count(*)::int from auth.users where id = '00000000-0000-0000-0000-0000000000e5'),
  0, 'a deletion stalled for over an hour is finished');
select is(
  (select count(*)::int from auth.users
   where id in ('00000000-0000-0000-0000-0000000000b2', '00000000-0000-0000-0000-0000000000d4',
                '00000000-0000-0000-0000-0000000000f6')),
  3, 'live members and sign-ups still in progress are kept');

select is(
  (select count(*)::int from public.analytics_delivery
   where actor_id = '00000000-0000-0000-0000-0000000000b2' and event = 'sign_up' and delivered_at is null),
  1, 'a live member''s queued sign_up survives cleanup until it can be sent');

select is(
  (select count(*)::int from cron.job where jobname = 'cleanup-accounts' and schedule = '*/15 * * * *'),
  1, 'cleanup is scheduled every 15 minutes');

select * from finish();
rollback;
