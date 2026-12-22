-- Redemption: an invite cannot be used more than once, and no profile exists without one.
begin;
select plan(27);

-- Start from empty tables so local data (e.g. from Maestro runs) can't affect counts.
-- Everything here is rolled back at the end.
delete from public.analytics_delivery;
delete from public.cohort_invites;
delete from private.invite_failures;
delete from auth.users;

insert into auth.users (id, email, email_confirmed_at, aud, role)
values
  ('00000000-0000-0000-0000-0000000000a1', 'first@example.test', now(), 'authenticated', 'authenticated'),
  ('00000000-0000-0000-0000-0000000000b2', 'second@example.test', now(), 'authenticated', 'authenticated'),
  ('00000000-0000-0000-0000-0000000000c3', 'unverified@example.test', null, 'authenticated', 'authenticated');

insert into public.cohort_invites (code, display_name, expires_at)
values
  ('ABCDE23456', 'Sam', now() + interval '7 days'),
  ('EXPRD23456', 'Old', now() - interval '1 minute'),
  ('SPARE23456', 'Kai', now() + interval '7 days');

-- Redemption runs as the service role, as it does from the redeem-invite Edge Function.
set local role service_role;

select is(public.preview_invite('ABCDE23456'), 'Sam', 'preview shows the display name of an unused invite');
select is(public.preview_invite('abcde-23456'), 'Sam', 'preview normalizes case, spaces and dashes');
select is(public.preview_invite('NOPE234567'), null, 'preview of an unknown code gives nothing');
select is(public.preview_invite('EXPRD23456'), null, 'preview of an expired code gives nothing');

select is(
  public.redeem_invite('00000000-0000-0000-0000-0000000000a1', 'NOPE234567', '1.0.0', 'ios') ->> 'status',
  'invalid_invite', 'an unknown code is refused');
select is(
  public.redeem_invite('00000000-0000-0000-0000-0000000000a1', 'EXPRD23456', '1.0.0', 'ios') ->> 'status',
  'invalid_invite', 'an expired code is refused');
select is(
  public.redeem_invite('00000000-0000-0000-0000-0000000000c3', 'ABCDE23456', '1.0.0', 'ios') ->> 'status',
  'email_unverified', 'a user whose email is not verified cannot redeem');
select is(
  public.redeem_invite(null, 'ABCDE23456', '1.0.0', 'ios') ->> 'status',
  'email_unverified', 'a missing user cannot redeem');
select is(
  public.redeem_invite('00000000-0000-0000-0000-0000000000a1', 'ABCDE23456', '9.9.9', 'ios') ->> 'status',
  'invalid_client', 'an unknown app version is refused');
select is(
  public.redeem_invite('00000000-0000-0000-0000-0000000000a1', 'ABCDE23456', '1.0.0', 'web') ->> 'status',
  'invalid_client', 'an unknown platform is refused');

reset role;
select is(
  (select count(*)::int from public.profiles),
  0, 'refused redemptions create no profile');
select is(
  (select used_by from public.cohort_invites where code = 'ABCDE23456'),
  null, 'refused redemptions leave the invite unused');
set local role service_role;

-- First use ------------------------------------------------------------------------
select is(
  public.redeem_invite('00000000-0000-0000-0000-0000000000a1', 'abcde-23456', '1.0.0', 'ios'),
  '{"status":"redeemed","display_name":"Sam"}'::jsonb,
  'a valid invite is redeemed and returns the display name');

reset role;
select is(
  (select display_name from public.profiles where id = '00000000-0000-0000-0000-0000000000a1'),
  'Sam', 'the profile takes its display name from the invite');
select matches(
  (select friend_code from public.profiles where id = '00000000-0000-0000-0000-0000000000a1'),
  '^[2-9A-HJKMNP-Z]{8}$', 'the profile gets a random 8-symbol friend code');
select is(
  (select outfit from public.profiles where id = '00000000-0000-0000-0000-0000000000a1'),
  '{}'::jsonb, 'the profile starts with an empty outfit');
select ok(
  (select used_by = '00000000-0000-0000-0000-0000000000a1' and used_at is not null
   from public.cohort_invites where code = 'ABCDE23456'),
  'the invite is marked used by the new member');
select is(
  (select count(*)::int from public.analytics_delivery
   where actor_id = '00000000-0000-0000-0000-0000000000a1'
     and event = 'sign_up' and app_version = '1.0.0' and platform = 'ios'
     and delivered_at is null),
  1, 'one sign_up event is queued in the same transaction');
set local role service_role;

-- Second use -------------------------------------------------------------------------
select is(public.preview_invite('ABCDE23456'), null, 'a used invite no longer previews');
select is(
  public.redeem_invite('00000000-0000-0000-0000-0000000000b2', 'ABCDE23456', '1.0.0', 'android') ->> 'status',
  'invalid_invite', 'a used invite cannot be redeemed by someone else');

reset role;
select is(
  (select count(*)::int from public.profiles where id = '00000000-0000-0000-0000-0000000000b2'),
  0, 'the second user gets no profile');
select is(
  (select used_by from public.cohort_invites where code = 'ABCDE23456'),
  '00000000-0000-0000-0000-0000000000a1'::uuid, 'the invite still belongs to the first member');
set local role service_role;

select is(
  public.redeem_invite('00000000-0000-0000-0000-0000000000a1', 'SPARE23456', '1.0.0', 'ios'),
  '{"status":"already_member","display_name":"Sam"}'::jsonb,
  'an existing member redeeming another invite is told they are already a member');

reset role;
select is(
  (select used_by from public.cohort_invites where code = 'SPARE23456'),
  null, 'an existing member does not consume a second invite');
select is(
  (select count(*)::int from public.analytics_delivery where actor_id = '00000000-0000-0000-0000-0000000000a1'),
  1, 'there is still only one sign_up for the member');

select throws_ok(
  $$update public.cohort_invites set used_by = '00000000-0000-0000-0000-0000000000a1', used_at = now()
    where code = 'SPARE23456'$$,
  '23505', null, 'one account can never hold two invites');

-- Account removal takes the used invite with it -----------------------------------------
delete from auth.users where id = '00000000-0000-0000-0000-0000000000a1';
select is(
  (select count(*)::int from public.cohort_invites where code = 'ABCDE23456'),
  0, 'a used invite is deleted along with its account');

select * from finish();
rollback;
