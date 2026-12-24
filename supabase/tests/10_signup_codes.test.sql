-- Asking for a code: who sends it, and at most one a minute per address.
begin;
select plan(18);
delete from auth.users;
delete from private.code_sends;
insert into auth.users (id, email, email_confirmed_at, aud, role) values
  ('00000000-0000-0000-0000-0000000000a1', 'member@codes.example.test', now(), 'authenticated', 'authenticated'),
  ('00000000-0000-0000-0000-0000000000b2', 'half@codes.example.test', null, 'authenticated', 'authenticated');
create function pg_temp.start(p_email text) returns text language sql as $$ select public.prepare_signup(p_email) ->> 'send' $$;
create function pg_temp.held() returns int language sql as $$ select count(*)::int from private.code_sends $$;

select ok((select relrowsecurity from pg_class where oid = 'private.code_sends'::regclass), 'RLS is enabled on code_sends');
select is(pg_temp.start(' MEMBER@codes.example.test '), 'client', 'a confirmed address gets the normal sign-in code from the app');
select is(pg_temp.held(), 0, 'and nothing is kept about it');
select is(pg_temp.start('new@codes.example.test'), 'invite', 'a new address is sent a code');
select is(pg_temp.start('New@codes.example.test'), 'none', 'but not twice in a minute, whatever its case');
select is(pg_temp.start('half@codes.example.test'), 'invite', 'someone who never entered their code can ask again');
select is(pg_temp.start('typo@codes.example.test'), 'invite', 'one address never holds up another');
select is(pg_temp.held(), 3, 'one row for each address');
select ok(not exists (select 1 from private.code_sends s where s::text like '%example%'), 'and no address in it');
update private.code_sends set reserved_at = now() - interval '61 seconds';
select is(pg_temp.start('new@codes.example.test'), 'invite', 'after a minute a new code can go out');
select throws_ok($$select public.prepare_signup(null)$$, 'P0001', null, 'an address is required');

-- A send that Auth reports as failed leaves nothing behind.
delete from private.code_sends;
create temp table first_send as select public.prepare_signup('gone@codes.example.test') as r;
select public.release_signup_send(gen_random_uuid());
select is(pg_temp.held(), 1, 'another attempt releases nothing');
select public.release_signup_send((r ->> 'send_id')::uuid) from first_send;
select is(pg_temp.held(), 0, 'a failed send is forgotten');
select is(pg_temp.start('gone@codes.example.test'), 'invite', 'so a retry can send at once');
create temp table retry as select r from first_send;
select public.release_signup_send((r ->> 'send_id')::uuid) from retry;
select is(pg_temp.held(), 1, 'and the late answer of the first attempt does not release the second');

-- Someone who deletes their account can be sent a code to join again straight away.
delete from private.code_sends;
select pg_temp.start('half@codes.example.test');
select public.begin_account_deletion('00000000-0000-0000-0000-0000000000b2');
select is(pg_temp.held(), 0, 'deleting an account forgets its last code');
-- The cleaner forgets the rest.
select pg_temp.start('new@codes.example.test');
select private.cleanup_accounts();
select is(pg_temp.held(), 1, 'the cleaner keeps a send that is under a minute old');
update private.code_sends set reserved_at = clock_timestamp() - interval '61 seconds';
select private.cleanup_accounts();
select is(pg_temp.held(), 0, 'and removes older ones');
select * from finish();
rollback;
