-- What only the server may touch: the analytics outbox, account deletion and cleanup.
begin;
select plan(11);
insert into auth.users (id, email, email_confirmed_at, aud, role) values
  ('00000000-0000-0000-0000-0000000000a1', 'one@service.example.test', now(), 'authenticated', 'authenticated');
select ok((select relrowsecurity from pg_class where oid = 'public.analytics_delivery'::regclass), 'RLS is enabled on the outbox');
set local role anon;
set local request.jwt.claims to '{"role":"anon"}';
select throws_ok(x.sql, '42501', null, 'signed out: cannot ' || x.what) from (values
  ('select * from public.analytics_delivery', 'read the outbox'),
  ($$insert into public.analytics_delivery (actor_id, event, app_version, platform) values ('00000000-0000-0000-0000-0000000000a1', 'sign_up', '1.0.0', 'ios')$$, 'write to the outbox'),
  ($$select public.begin_account_deletion('00000000-0000-0000-0000-0000000000a1')$$, 'freeze an account'),
  ('select private.cleanup_accounts()', 'run account cleanup')) as x (sql, what);
reset role;
set local role authenticated;
set local request.jwt.claims to '{"sub":"00000000-0000-0000-0000-0000000000a1","role":"authenticated"}';
select throws_ok(x.sql, '42501', null, 'a member: cannot ' || x.what) from (values
  ('select * from public.analytics_delivery', 'read the outbox'),
  ($$insert into public.analytics_delivery (actor_id, event, app_version, platform) values ('00000000-0000-0000-0000-0000000000a1', 'sign_up', '1.0.0', 'ios')$$, 'write to the outbox'),
  ('update public.analytics_delivery set actor_id = null', 'change it'),
  ('delete from public.analytics_delivery', 'empty it'),
  ($$select public.begin_account_deletion('00000000-0000-0000-0000-0000000000a1')$$, 'freeze an account, even their own'),
  ('select private.cleanup_accounts()', 'run account cleanup')) as x (sql, what);
reset role;
select * from finish();
rollback;
