-- A send that Auth reports as failed leaves no hashed address behind.
begin;
select plan(7);
delete from auth.users;
delete from private.code_sends;
delete from private.pending_signups;
insert into public.cohort_invites (code, display_name, expires_at) values
  ('RESET23456', 'Di', now() + interval '1 day'), ('RESET34567', 'Di', now() + interval '1 day');

create temp table first_send as select public.prepare_signup('k', 'RESET23456', 'gone@example.test') as r;
select is((select count(*)::int from private.code_sends) + (select count(*)::int from private.pending_signups), 2,
  'the hash is held while the email is being sent');
select public.release_signup_send(gen_random_uuid());
select is((select count(*)::int from private.code_sends) + (select count(*)::int from private.pending_signups), 2,
  'another attempt releases nothing');
select public.release_signup_send((r ->> 'send_id')::uuid) from first_send;
select is((select count(*)::int from private.code_sends), 0, 'a failed send leaves no send row');
select is((select count(*)::int from private.pending_signups), 0, 'and no pending sign-up');
select is(public.prepare_signup('k', 'RESET23456', 'gone@example.test') ->> 'send', 'invite', 'a retry can send at once');

-- An unverified account from an earlier send must stay findable for cleanup.
create temp table second_send as select public.prepare_signup('k', 'RESET34567', 'half@example.test') as r;
insert into auth.users (id, email, aud, role)
values ('00000000-0000-0000-0000-0000000000e1', 'half@example.test', 'authenticated', 'authenticated');
select public.release_signup_send((r ->> 'send_id')::uuid) from second_send;
select is((select count(*)::int from private.code_sends where email_hash = private.email_hash('half@example.test')), 0,
  'the send is released');
select is((select count(*)::int from private.pending_signups where code = 'RESET34567'), 1,
  'but the unverified account is still tracked');
select * from finish();
rollback;
