-- Invite checks are rate-limited: 5 failed attempts per client per 15 minutes.
begin;
select plan(19);

-- Start from empty tables so local data (e.g. from Maestro runs) can't affect counts.
-- Everything here is rolled back at the end.
delete from public.analytics_delivery;
delete from public.cohort_invites;
delete from private.invite_failures;
delete from auth.users;

insert into public.cohort_invites (code, display_name, expires_at)
values
  ('ABCDE23456', 'Sam', now() + interval '7 days'),
  ('EXPRD23456', 'Old', now() - interval '1 minute');

select ok(
  (select relrowsecurity from pg_class where oid = 'private.invite_failures'::regclass),
  'RLS is enabled on invite_failures'
);

-- Clients can't use it ------------------------------------------------------------
set local role anon;
select throws_ok($$select public.check_invite('k', 'ABCDE23456')$$, '42501', null,
  'a signed-out client cannot call check_invite');
reset role;
set local role authenticated;
select throws_ok($$select public.check_invite('k', 'ABCDE23456')$$, '42501', null,
  'a signed-in client cannot call check_invite');
select throws_ok('select * from private.invite_failures', '42501', null,
  'a signed-in client cannot read invite failures');
reset role;

set local role service_role;

select is(public.check_invite('client-a', 'abcde-23456'),
  '{"status":"valid","display_name":"Sam"}'::jsonb, 'a valid code passes and returns its name');

-- Four unknown codes, then the fifth hits the limit.
select is(public.check_invite('client-a', 'ZZZZZ99991') ->> 'status', 'invalid_invite', 'failure 1');
select is(public.check_invite('client-a', 'ZZZZZ99992') ->> 'status', 'invalid_invite', 'failure 2');
select is(public.check_invite('client-a', 'ZZZZZ99993') ->> 'status', 'invalid_invite', 'failure 3');
select is(public.check_invite('client-a', 'ZZZZZ99994') ->> 'status', 'invalid_invite', 'failure 4');
select is(public.check_invite('client-a', 'ZZZZZ99995') ->> 'status', 'invalid_invite', 'failure 5');
select is(public.check_invite('client-a', 'ABCDE23456'),
  '{"status":"rate_limited"}'::jsonb,
  'after 5 failures even a valid code is refused, and its name is not revealed');
select is(public.check_invite('client-a', 'ZZZZZ99996') ->> 'status', 'rate_limited',
  'further guesses are refused');

reset role;
select is((select count(*)::int from private.invite_failures), 5,
  'refusals while limited are not recorded as more failures');
set local role service_role;

select is(public.check_invite('client-b', 'ABCDE23456') ->> 'status', 'valid',
  'another client is not affected');

-- Used and expired codes are refused but are not guesses, so they don't count.
select is(public.check_invite('client-c', 'EXPRD23456') ->> 'status', 'invalid_invite',
  'an expired code is refused');
reset role;
select is((select count(*)::int from private.invite_failures where client_key = 'client-c'), 0,
  'an expired code does not count as a failed guess');

-- Failures older than 15 minutes no longer count.
update private.invite_failures set failed_at = now() - interval '16 minutes' where client_key = 'client-a';
set local role service_role;
select is(public.check_invite('client-a', 'ABCDE23456') ->> 'status', 'valid',
  'the limit lifts after 15 minutes');
reset role;

insert into private.invite_failures (client_key, failed_at)
values ('client-d', now() - interval '16 minutes'), ('client-d', now() - interval '20 minutes'),
       ('client-e', now() - interval '1 minute');
select is(private.purge_invite_failures(), 2, 'the purge job removes failures older than 15 minutes');
select is(
  (select count(*)::int from cron.job where jobname = 'purge-invite-failures' and schedule = '*/15 * * * *'),
  1, 'the purge runs every 15 minutes');

select * from finish();
rollback;
