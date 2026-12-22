-- Codex finding 4: pending sign-ups before the email is verified.
-- redeem-invite creates new users unconfirmed (Auth's invite email carries the code), and each
-- invite holds at most one pending address. prepare_signup reserves it and the email before Auth is
-- contacted; bind_signup checks afterwards that the reservation still stands.
begin;
select plan(46);

delete from public.analytics_delivery;
delete from public.cohort_invites;
delete from private.invite_failures;
delete from auth.users;

insert into auth.users (id, email, email_confirmed_at, created_at, aud, role) values
  ('00000000-0000-0000-0000-0000000000b1', 'one@binding.example.test', null, now(), 'authenticated', 'authenticated'),
  ('00000000-0000-0000-0000-0000000000b2', 'two@binding.example.test', null, now(), 'authenticated', 'authenticated'),
  ('00000000-0000-0000-0000-0000000000b3', 'three@binding.example.test', null, now(), 'authenticated', 'authenticated'),
  ('00000000-0000-0000-0000-0000000000bc', 'member@binding.example.test', now(), now(), 'authenticated', 'authenticated');
insert into public.cohort_invites (code, display_name, expires_at) values
  ('ABCDE23456', 'Ana', now() + interval '7 days'),
  ('BCDEF23456', 'Ben', now() + interval '7 days'),
  ('CDEFG23456', 'Cy', now() + interval '7 days'),
  ('EXPRD23456', 'Old', now() - interval '1 minute');

-- Clients can't use any of it --------------------------------------------------------------
set local role anon;
select throws_ok($$select public.prepare_signup('k', 'ABCDE23456', 'x@example.test')$$, '42501', null,
  'a signed-out client cannot call prepare_signup');
select throws_ok($$select public.bind_signup('ABCDE23456', '00000000-0000-0000-0000-0000000000b1')$$, '42501', null,
  'a signed-out client cannot call bind_signup');
reset role;
set local role authenticated;
select throws_ok($$select public.prepare_signup('k', 'ABCDE23456', 'x@example.test')$$, '42501', null,
  'a signed-in client cannot call prepare_signup');
select throws_ok('select * from private.pending_signups', '42501', null,
  'a signed-in client cannot read pending sign-ups');
reset role;
select ok((select relrowsecurity from pg_class where oid = 'private.pending_signups'::regclass),
  'RLS is enabled on pending_signups');

set local role service_role;

-- What to send ---------------------------------------------------------------------------
select is(public.prepare_signup('k', 'abcde-23456', 'MEMBER@binding.example.test'),
  '{"status":"ok","send":"client"}'::jsonb,
  'a confirmed account gets the normal sign-in code from the app, not an invite');
select is(public.prepare_signup('k', 'ABCDE23456', 'one@binding.example.test') - 'send_id',
  '{"status":"ok","send":"invite"}'::jsonb, 'a new email gets an invite email with a code');
reset role;
delete from private.pending_signups;
delete from private.code_sends;
set local role service_role;
select is(public.prepare_signup('k', 'EXPRD23456', 'one@binding.example.test'),
  '{"status":"invalid_invite"}'::jsonb, 'an expired invite starts nothing');
select is(public.prepare_signup('k', 'ZZZZZ99999', 'one@binding.example.test'),
  '{"status":"invalid_invite"}'::jsonb, 'an unknown invite starts nothing');

-- Binding and repeats ----------------------------------------------------------------------
select is(public.prepare_signup('k', 'ABCDE23456', 'one@binding.example.test') ->> 'send', 'invite', 'one starts');
select is(public.bind_signup('ABCDE23456', '00000000-0000-0000-0000-0000000000b1'),
  '{"status":"ok"}'::jsonb, 'the invited user is bound to the invite');
select is(public.prepare_signup('k', 'ABCDE23456', 'one@binding.example.test'),
  '{"status":"ok","send":"none"}'::jsonb, 'a repeat start within a minute sends no new email');
reset role;
update private.code_sends set reserved_at = now() - interval '2 minutes';
set local role service_role;
select is(public.prepare_signup('k', 'ABCDE23456', 'one@binding.example.test') - 'send_id',
  '{"status":"ok","send":"invite"}'::jsonb, 'after a minute the code can be sent again');
select is(public.bind_signup('ABCDE23456', '00000000-0000-0000-0000-0000000000b1'),
  '{"status":"ok"}'::jsonb, 'binding the same user again is fine');
reset role;
select cmp_ok((select reserved_at from private.code_sends where email_hash = private.email_hash('one@binding.example.test')),
  '>', now() - interval '1 minute', 'and records the new send time');
select is((select count(*)::int from private.invite_failures where client_key = 'k'),
  0, 'repeat starts for the same email are not failed attempts');

-- A different email replaces the earlier unconfirmed user -----------------------------------
set local role service_role;
select is(public.prepare_signup('k', 'ABCDE23456', 'two@binding.example.test') ->> 'send', 'invite',
  'someone who mistyped can correct their address straight away');
select is(public.bind_signup('ABCDE23456', '00000000-0000-0000-0000-0000000000b2'),
  '{"status":"ok"}'::jsonb, 'a different email takes over the invite');
reset role;
select is((select count(*)::int from auth.users where id = '00000000-0000-0000-0000-0000000000b1'),
  0, 'the replaced, unconfirmed user is removed');
select is((select email_hash from private.pending_signups where code = 'ABCDE23456'),
  private.email_hash('two@binding.example.test'), 'the invite holds one pending address');
set local role service_role;
select is(public.prepare_signup('k', 'ABCDE23456', 'one@binding.example.test'),
  '{"status":"ok","send":"wait"}'::jsonb, 'switching back within the minute is told to wait, not sent a second email');
reset role;
select is((select count(*)::int from private.invite_failures where client_key = 'k'),
  1, 'switching email counts as a failed attempt for the client');

-- A confirmed pending user proved their inbox, so they are never removed.
update auth.users set email_confirmed_at = now() where id = '00000000-0000-0000-0000-0000000000b2';
set local role service_role;
select is(public.prepare_signup('k', 'ABCDE23456', 'three@binding.example.test') ->> 'send', 'invite', 'a third email starts');
select is(public.bind_signup('ABCDE23456', '00000000-0000-0000-0000-0000000000b3'),
  '{"status":"ok"}'::jsonb, 'a third email takes over the invite');
reset role;
select is((select count(*)::int from auth.users where id = '00000000-0000-0000-0000-0000000000b2'),
  1, 'a replaced user who already verified their email is kept');
select is((select count(*)::int from private.pending_signups), 1, 'still one pending user per invite');

-- Moving to another invite --------------------------------------------------------------------
set local role service_role;
select is(public.prepare_signup('k', 'CDEFG23456', 'three@binding.example.test'),
  '{"status":"ok","send":"none"}'::jsonb, 'the same address on another invite sends no second email');
select is(public.bind_signup('CDEFG23456', '00000000-0000-0000-0000-0000000000b3'),
  '{"status":"ok"}'::jsonb, 'a pending user can switch to another invite');
reset role;
select is((select array_agg(code order by code)::text from private.pending_signups
           where email_hash = private.email_hash('three@binding.example.test')),
  '{CDEFG23456}', 'and is pending on that invite only');
select is((select count(*)::int from auth.users where id = '00000000-0000-0000-0000-0000000000b3'),
  1, 'switching invites keeps the user');

-- Used invites ----------------------------------------------------------------------------------
select is(public.redeem_invite('00000000-0000-0000-0000-0000000000bc', 'BCDEF23456', '1.0.0', 'ios') ->> 'status',
  'redeemed', 'a member uses BCDEF');
set local role service_role;
select is(public.prepare_signup('k', 'BCDEF23456', 'new@binding.example.test'),
  '{"status":"invalid_invite"}'::jsonb, 'a used invite starts nothing');
select is(public.bind_signup('BCDEF23456', '00000000-0000-0000-0000-0000000000b3'),
  '{"status":"invalid_invite"}'::jsonb, 'and binds nothing');
reset role;

update auth.users set email_confirmed_at = now() where id = '00000000-0000-0000-0000-0000000000b3';
select is(public.redeem_invite('00000000-0000-0000-0000-0000000000b3', 'CDEFG23456', '1.0.0', 'ios') ->> 'status',
  'redeemed', 'the pending user verifies and joins');
select is((select count(*)::int from private.pending_signups where code = 'CDEFG23456'),
  0, 'joining clears the pending sign-up');

-- Codex re-review, finding 4: correcting a typo to an address that is already verified ----------
insert into auth.users (id, email, email_confirmed_at, created_at, aud, role) values
  ('00000000-0000-0000-0000-0000000000b4', 'typo@binding.example.test', null, now(), 'authenticated', 'authenticated');
delete from private.invite_failures;
set local role service_role;
select is(public.prepare_signup('k', 'ABCDE23456', 'typo@binding.example.test') ->> 'send', 'invite', 'a typo starts');
select is(public.bind_signup('ABCDE23456', '00000000-0000-0000-0000-0000000000b4') ->> 'status', 'ok', 'and is bound');
select is(public.prepare_signup('k', 'ABCDE23456', 'two@binding.example.test'),
  '{"status":"ok","send":"client"}'::jsonb, 'the correction is a verified address');
reset role;
select is((select count(*)::int from auth.users where id = '00000000-0000-0000-0000-0000000000b4'), 0,
  'the unverified typo is removed');
select is((select count(*)::int from private.pending_signups where code = 'ABCDE23456'), 0, 'nothing stays pending');
select is((select count(*)::int from private.invite_failures where client_key = 'k'), 1, 'the switch is counted');
select is(public.redeem_invite('00000000-0000-0000-0000-0000000000b2', 'ABCDE23456', '1.0.0', 'ios') ->> 'status',
  'redeemed', 'and the corrected person joins');

-- A failed send can be retried at once; only its own reservation is released -------------------
insert into public.cohort_invites (code, display_name, expires_at) values ('DEFGH23456', 'Di', now() + interval '7 days');
create temp table sends as
select public.prepare_signup('k', 'DEFGH23456', 'retry@binding.example.test') as r;
select public.release_signup_send(gen_random_uuid());
select is(public.prepare_signup('k', 'DEFGH23456', 'retry@binding.example.test') ->> 'send', 'none',
  'another attempt cannot release the reservation');
select public.release_signup_send((r ->> 'send_id')::uuid) from sends;
select is(public.prepare_signup('k', 'DEFGH23456', 'retry@binding.example.test') ->> 'send', 'invite',
  'after a reported failure the email can be sent again at once');

-- The switch charge respects the limit even if the check passed a moment earlier ----------------
delete from private.invite_failures;
insert into private.invite_failures (client_key) select 'k' from generate_series(1, 30);
select is(public.prepare_signup('k', 'DEFGH23456', 'late@binding.example.test'),
  '{"status":"rate_limited"}'::jsonb, 'a client at the limit cannot switch address');
select is((select email_hash from private.pending_signups where code = 'DEFGH23456'),
  private.email_hash('retry@binding.example.test'), 'and nothing changes');

select * from finish();
rollback;
