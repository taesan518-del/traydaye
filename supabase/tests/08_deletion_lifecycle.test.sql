-- Codex findings 1 and 2: the deletion boundary.
-- Deletion intent is recorded whether or not a profile exists yet, it is serialized with
-- redemption, it revokes sessions, and a frozen account never sees a display name again.
begin;
select plan(32);

delete from public.analytics_delivery;
delete from public.cohort_invites;
delete from private.invite_failures;
delete from auth.users;

-- m joins then deletes; p deletes before joining; s is a live, signed-in user who hasn't joined.
insert into auth.users (id, email, email_confirmed_at, created_at, aud, role) values
  ('00000000-0000-0000-0000-0000000000d1', 'm@lifecycle.example.test', now(), now(), 'authenticated', 'authenticated'),
  ('00000000-0000-0000-0000-0000000000d2', 'p@lifecycle.example.test', now(), now(), 'authenticated', 'authenticated'),
  ('00000000-0000-0000-0000-0000000000d3', 's@lifecycle.example.test', now(), now(), 'authenticated', 'authenticated');
insert into public.cohort_invites (code, display_name, expires_at) values
  ('ABCDE23456', 'Mia', now() + interval '7 days'),
  ('BCDEF23456', 'Pat', now() + interval '7 days'),
  ('CDEFG23456', 'Sol', now() + interval '7 days');
insert into auth.sessions (id, user_id, created_at) values
  ('00000000-0000-0000-0000-0000000005d1', '00000000-0000-0000-0000-0000000000d1', now()),
  ('00000000-0000-0000-0000-0000000005d2', '00000000-0000-0000-0000-0000000000d2', now()),
  ('00000000-0000-0000-0000-0000000005d3', '00000000-0000-0000-0000-0000000000d3', now());
insert into auth.refresh_tokens (token, user_id, session_id, revoked, created_at) values
  ('lifecycle-rt-1', '00000000-0000-0000-0000-0000000000d1', '00000000-0000-0000-0000-0000000005d1', false, now()),
  ('lifecycle-rt-2', '00000000-0000-0000-0000-0000000000d2', '00000000-0000-0000-0000-0000000005d2', false, now());

-- Order A: redemption, then deletion -------------------------------------------------------
select is(public.redeem_invite('00000000-0000-0000-0000-0000000000d1', 'ABCDE23456', '1.0.0', 'ios') ->> 'status',
  'redeemed', 'm joins');
select lives_ok($$select public.begin_account_deletion('00000000-0000-0000-0000-0000000000d1')$$,
  'm starts deleting their account');
select is((select count(*)::int from private.account_deletions where user_id = '00000000-0000-0000-0000-0000000000d1'),
  1, 'deletion intent is recorded for a member');
select isnt((select deleting_at from public.profiles where id = '00000000-0000-0000-0000-0000000000d1'),
  null, 'the profile is frozen');
select is((select count(*)::int from public.analytics_delivery where actor_id = '00000000-0000-0000-0000-0000000000d1'),
  0, 'the pending sign_up is cancelled');
select is((select count(*)::int from auth.sessions where user_id = '00000000-0000-0000-0000-0000000000d1'),
  0, 'the freeze revokes every session');
select is((select count(*)::int from auth.refresh_tokens where session_id = '00000000-0000-0000-0000-0000000005d1'),
  0, 'the freeze revokes refresh tokens with their sessions');
select is(public.redeem_invite('00000000-0000-0000-0000-0000000000d1', 'ABCDE23456', '1.0.0', 'ios'),
  '{"status":"account_deleting"}'::jsonb, 'a completion retry after the freeze discloses no name');
select is(public.redeem_invite('00000000-0000-0000-0000-0000000000d1', 'CDEFG23456', '1.0.0', 'ios'),
  '{"status":"account_deleting"}'::jsonb, 'a frozen member cannot join again with another invite');
select is(public.preview_invite_for('client-l', '00000000-0000-0000-0000-0000000000d1', 'BCDEF23456'),
  '{"status":"account_deleting"}'::jsonb, 'a frozen member previewing a valid code sees no name');

-- Order B: deletion before redemption (no profile yet) --------------------------------------
select lives_ok($$select public.begin_account_deletion('00000000-0000-0000-0000-0000000000d2')$$,
  'p starts deleting before joining');
select is((select count(*)::int from private.account_deletions where user_id = '00000000-0000-0000-0000-0000000000d2'),
  1, 'deletion intent is recorded without a profile');
select is((select count(*)::int from auth.sessions where user_id = '00000000-0000-0000-0000-0000000000d2'),
  0, 'the freeze revokes sessions of a user without a profile');
select is(public.redeem_invite('00000000-0000-0000-0000-0000000000d2', 'BCDEF23456', '1.0.0', 'ios'),
  '{"status":"account_deleting"}'::jsonb, 'redemption after the freeze is refused');
select is((select used_by from public.cohort_invites where code = 'BCDEF23456'),
  null, 'the refused redemption leaves the invite unused');
select is((select count(*)::int from public.profiles where id = '00000000-0000-0000-0000-0000000000d2'),
  0, 'the refused redemption creates no profile');
select is((select count(*)::int from public.analytics_delivery where actor_id = '00000000-0000-0000-0000-0000000000d2'),
  0, 'the refused redemption queues no event');
select is(public.preview_invite_for('client-l', '00000000-0000-0000-0000-0000000000d2', 'BCDEF23456'),
  '{"status":"account_deleting"}'::jsonb, 'a frozen user without a profile previewing a valid code sees no name');
select is(public.preview_invite_for('client-l', '00000000-0000-0000-0000-0000000000d3', 'BCDEF23456'),
  '{"status":"valid","display_name":"Pat"}'::jsonb, 'a live user still previews the same code');
select is((select count(*)::int from auth.sessions where user_id = '00000000-0000-0000-0000-0000000000d3'),
  1, 'other users keep their sessions');

-- Repeats --------------------------------------------------------------------------------
update private.account_deletions set requested_at = now() - interval '10 minutes'
where user_id = '00000000-0000-0000-0000-0000000000d2';
select public.begin_account_deletion('00000000-0000-0000-0000-0000000000d2');
select cmp_ok((select requested_at from private.account_deletions where user_id = '00000000-0000-0000-0000-0000000000d2'),
  '<', now() - interval '5 minutes', 'a repeated freeze keeps the first request time');
select lives_ok($$select public.begin_account_deletion('00000000-0000-0000-0000-00000000dead')$$,
  'freezing a user that no longer exists is a no-op');
select is((select count(*)::int from private.account_deletions where user_id = '00000000-0000-0000-0000-00000000dead'),
  0, 'and records nothing');

-- The app can ask about its own account only ----------------------------------------------
select is(public.redeem_invite('00000000-0000-0000-0000-0000000000d3', 'CDEFG23456', '1.0.0', 'ios') ->> 'status',
  'redeemed', 's joins');
set local role authenticated;
set local request.jwt.claims to '{"sub":"00000000-0000-0000-0000-0000000000d1","role":"authenticated"}';
select is(public.account_state(), 'deleting', 'a frozen member sees their account is being deleted');
set local request.jwt.claims to '{"sub":"00000000-0000-0000-0000-0000000000d2","role":"authenticated"}';
select is(public.account_state(), 'deleting', 'so does a frozen user without a profile');
set local request.jwt.claims to '{"sub":"00000000-0000-0000-0000-0000000000d3","role":"authenticated"}';
select is(public.account_state(), 'member', 'a live member is a member');
select throws_ok('select * from private.account_deletions', '42501', null,
  'a signed-in client cannot read deletion records');
select throws_ok($$select public.account_deletion_pending('00000000-0000-0000-0000-0000000000d1')$$, '42501', null,
  'a signed-in client cannot ask about other accounts');
reset role;
set local role anon;
set local request.jwt.claims to '{"role":"anon"}';
select throws_ok('select public.account_state()', '42501', null, 'a signed-out client cannot call account_state');
reset role;

-- A failed Auth removal is finished by cleanup ---------------------------------------------
select private.cleanup_accounts();
select is((select count(*)::int from auth.users where id in (
  '00000000-0000-0000-0000-0000000000d1', '00000000-0000-0000-0000-0000000000d2')),
  2, 'cleanup leaves deletions younger than an hour to the app');
update private.account_deletions set requested_at = now() - interval '2 hours';
select private.cleanup_accounts();
select is((select array_agg(id order by id)::text from auth.users),
  '{00000000-0000-0000-0000-0000000000d3}',
  'cleanup removes stalled deletions, with or without a profile, and nobody else');

select * from finish();
rollback;
