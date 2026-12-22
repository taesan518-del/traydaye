-- cohort_invites and the outbox are service-only; redemption functions are not callable by clients.
begin;
select plan(28);

-- Start from empty tables so local data (e.g. from Maestro runs) can't affect counts.
-- Everything here is rolled back at the end.
delete from public.analytics_delivery;
delete from public.cohort_invites;
delete from private.invite_failures;
delete from auth.users;

insert into auth.users (id, email, email_confirmed_at, aud, role)
values ('00000000-0000-0000-0000-0000000000a1', 'member@example.test', now(), 'authenticated', 'authenticated');
insert into public.profiles (id, display_name, friend_code)
values ('00000000-0000-0000-0000-0000000000a1', 'Alex', 'AAAA2222');

insert into public.cohort_invites (code, display_name, expires_at)
values ('ABCDE23456', 'Sam', now() + interval '7 days');

select ok(
  (select relrowsecurity from pg_class where oid = 'public.cohort_invites'::regclass),
  'RLS is enabled on cohort_invites'
);
select ok(
  (select relrowsecurity from pg_class where oid = 'public.analytics_delivery'::regclass),
  'RLS is enabled on analytics_delivery'
);

-- Signed out --------------------------------------------------------------------
set local role anon;
set local request.jwt.claims to '{"role":"anon"}';

select throws_ok('select * from public.cohort_invites', '42501', null,
  'a signed-out client cannot read invites');
select throws_ok(
  $$insert into public.cohort_invites (code, display_name, expires_at)
    values ('ZZZZZ99999', 'Eve', now() + interval '1 day')$$,
  '42501', null, 'a signed-out client cannot create invites');
select throws_ok($$update public.cohort_invites set used_at = now()$$, '42501', null,
  'a signed-out client cannot update invites');
select throws_ok('delete from public.cohort_invites', '42501', null,
  'a signed-out client cannot delete invites');
select throws_ok('select * from public.analytics_delivery', '42501', null,
  'a signed-out client cannot read the outbox');
select throws_ok($$select public.preview_invite('ABCDE23456')$$, '42501', null,
  'a signed-out client cannot call preview_invite');
select throws_ok(
  $$select public.redeem_invite('00000000-0000-0000-0000-0000000000a1', 'ABCDE23456', '1.0.0', 'ios')$$,
  '42501', null, 'a signed-out client cannot call redeem_invite');
select throws_ok(
  $$select public.begin_account_deletion('00000000-0000-0000-0000-0000000000a1')$$,
  '42501', null, 'a signed-out client cannot call begin_account_deletion');
select throws_ok($$select private.issue_invite('Eve', now() + interval '1 day')$$, '42501', null,
  'a signed-out client cannot issue invites');

reset role;

-- Signed-in member --------------------------------------------------------------
set local role authenticated;
set local request.jwt.claims to '{"sub":"00000000-0000-0000-0000-0000000000a1","role":"authenticated"}';

select throws_ok('select * from public.cohort_invites', '42501', null,
  'a member cannot read invites');
select throws_ok(
  $$insert into public.cohort_invites (code, display_name, expires_at)
    values ('ZZZZZ99999', 'Eve', now() + interval '1 day')$$,
  '42501', null, 'a member cannot create invites');
select throws_ok(
  $$update public.cohort_invites set used_by = '00000000-0000-0000-0000-0000000000a1', used_at = now()$$,
  '42501', null, 'a member cannot consume an invite directly');
select throws_ok('delete from public.cohort_invites', '42501', null,
  'a member cannot delete invites');
select throws_ok('select * from public.analytics_delivery', '42501', null,
  'a member cannot read the outbox');
select throws_ok(
  $$insert into public.analytics_delivery (actor_id, event, app_version, platform)
    values ('00000000-0000-0000-0000-0000000000a1', 'sign_up', '1.0.0', 'ios')$$,
  '42501', null, 'a member cannot write to the outbox');
select throws_ok($$select public.preview_invite('ABCDE23456')$$, '42501', null,
  'a member cannot call preview_invite');
select throws_ok(
  $$select public.redeem_invite('00000000-0000-0000-0000-0000000000a1', 'ABCDE23456', '1.0.0', 'ios')$$,
  '42501', null, 'a member cannot call redeem_invite directly');
select throws_ok(
  $$select public.begin_account_deletion('00000000-0000-0000-0000-0000000000a1')$$,
  '42501', null, 'a member cannot call begin_account_deletion directly');
select throws_ok($$select private.cleanup_accounts()$$, '42501', null,
  'a member cannot run account cleanup');

reset role;

-- Constraints ---------------------------------------------------------------------
select matches(
  private.issue_invite('Robin', now() + interval '30 days'),
  '^[2-9A-HJKMNP-Z]{10}$',
  'issue_invite returns a 10-symbol code from the unambiguous alphabet'
);
select lives_ok(
  $$insert into public.cohort_invites (code, display_name, expires_at)
    values ('BCDEF34567', 'Zoë', now() + interval '1 day')$$,
  'a display name may use non-ASCII letters'
);
select throws_ok(
  $$insert into public.cohort_invites (code, display_name, expires_at)
    values ('CDEFG45678', 'Al3x', now() + interval '1 day')$$,
  '23514', null, 'a display name with digits is rejected');
select throws_ok(
  $$insert into public.cohort_invites (code, display_name, expires_at)
    values ('CDEFG45678', '', now() + interval '1 day')$$,
  '23514', null, 'an empty display name is rejected');
select throws_ok(
  $$insert into public.cohort_invites (code, display_name, expires_at)
    values ('CDEFG45678', repeat('a', 31), now() + interval '1 day')$$,
  '23514', null, 'a display name over 30 letters is rejected');
select throws_ok(
  $$insert into public.cohort_invites (code, display_name, expires_at)
    values ('abcde23456', 'Kim', now() + interval '1 day')$$,
  '23514', null, 'an invite code outside the alphabet is rejected');
select throws_ok(
  $$insert into public.cohort_invites (code, display_name, expires_at, used_by)
    values ('DEFGH56789', 'Kim', now() + interval '1 day', '00000000-0000-0000-0000-0000000000a1')$$,
  '23514', null, 'used_by and used_at must be set together');

select * from finish();
rollback;
