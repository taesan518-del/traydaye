-- Codex finding 6: a code that was ever issued is never a "guess", even after its invite row is
-- gone with its account, and it can never be issued again. The record keeps only a hash of the
-- code: no name, no account, no time.
begin;
select plan(14);

delete from public.analytics_delivery;
delete from public.cohort_invites;
delete from private.invite_failures;
delete from auth.users;

select ok((select relrowsecurity from pg_class where oid = 'private.issued_invite_codes'::regclass),
  'RLS is enabled on issued_invite_codes');
select columns_are('private', 'issued_invite_codes', array['code_hash'],
  'the record holds only a hash of the code');
set local role authenticated;
select throws_ok('select * from private.issued_invite_codes', '42501', null,
  'a signed-in client cannot read issued codes');
reset role;

insert into auth.users (id, email, email_confirmed_at, created_at, aud, role) values
  ('00000000-0000-0000-0000-0000000000e1', 'gone@issued.example.test', now(), now(), 'authenticated', 'authenticated');
create temp table i_ctx as
select private.issue_invite('Gil', now() + interval '1 day') as used_code,
       private.issue_invite('Hal', now() + interval '1 day') as revoked_code;
grant select on i_ctx to service_role;

select is((select count(*)::int from private.issued_invite_codes
           where code_hash = extensions.digest(used_code, 'sha256')), 1,
  'issuing a code records its hash') from i_ctx;
select is((select count(*)::int from private.issued_invite_codes c
           where position(convert_to(used_code, 'UTF8') in c.code_hash) > 0), 0,
  'the code itself is not stored') from i_ctx;

select is(public.redeem_invite('00000000-0000-0000-0000-0000000000e1', used_code, '1.0.0', 'ios') ->> 'status',
  'redeemed', 'the code is used') from i_ctx;
delete from auth.users where id = '00000000-0000-0000-0000-0000000000e1';
delete from public.cohort_invites where code = (select revoked_code from i_ctx);
select is((select count(*)::int from public.cohort_invites), 0,
  'the used invite went with its account, and San revoked the other');
select is((select count(*)::int from private.issued_invite_codes
           where code_hash in (extensions.digest(used_code, 'sha256'), extensions.digest(revoked_code, 'sha256'))), 2,
  'both records remain') from i_ctx;

set local role service_role;
select is(public.check_invite('client-i', used_code), '{"status":"invalid_invite"}'::jsonb,
  'a deleted account''s code is refused') from i_ctx;
select is(public.check_invite('client-i', lower(revoked_code)), '{"status":"invalid_invite"}'::jsonb,
  'a revoked code is refused') from i_ctx;
select is(public.check_invite('client-i', 'ZZZZZ99999') ->> 'status', 'invalid_invite',
  'a never-issued code is refused');
reset role;
select is((select count(*)::int from private.invite_failures where client_key = 'client-i'), 1,
  'only the never-issued code counted as a failed guess');

select throws_ok(
  format($$insert into public.cohort_invites (code, display_name, expires_at) values (%L, 'Ivy', now() + interval '1 day')$$,
         (select used_code from i_ctx)),
  '23505', null, 'a used code can never be issued again');
select throws_ok(
  format($$insert into public.cohort_invites (code, display_name, expires_at) values (%L, 'Ivy', now() + interval '1 day')$$,
         (select revoked_code from i_ctx)),
  '23505', null, 'nor can a revoked one');

select * from finish();
rollback;
