-- Codex review 3: no photo is sent for checking once its deletion has begun, and deletion is not
-- confirmed while one is being sent.
begin;
select plan(21);
delete from auth.users;
set local storage.allow_delete_query = 'true';
delete from storage.objects where bucket_id = 'tray-photos';
insert into auth.users (id, email, email_confirmed_at, aud, role) values
  ('00000000-0000-0000-0000-0000000000a1', 'owner@example.test', now(), 'authenticated', 'authenticated');
insert into public.profiles (id, display_name, friend_code) values ('00000000-0000-0000-0000-0000000000a1', 'Alex', 'AAAA2222');
\set a '00000000-0000-0000-0000-0000000000a1'
create function pg_temp.claimed() returns uuid language plpgsql as $$
declare v uuid; begin
  v := (public.reserve_tray('00000000-0000-0000-0000-0000000000a1', gen_random_uuid(), 'exam', current_date) ->> 'tray_id')::uuid;
  insert into storage.objects (bucket_id, name) values ('tray-photos', '00000000-0000-0000-0000-0000000000a1/' || v || '.jpg');
  perform public.finish_tray('00000000-0000-0000-0000-0000000000a1', v, '1.0.0', 'ios');
  perform public.claim_check((select claim from public.privacy_checks where tray_id = v));
  return v; end $$;
create function pg_temp.send(p_tray uuid) returns integer language sql as $$
  select public.start_send((select claim from public.privacy_checks where tray_id = p_tray)) $$;
create function pg_temp.done(p_tray uuid) returns void language sql as $$
  select public.end_send((select claim from public.privacy_checks where tray_id = p_tray)) $$;
create function pg_temp.remove(p_tray uuid) returns void language sql as $$
  delete from storage.objects where bucket_id = 'tray-photos' and name like '%/' || p_tray || '.jpg' $$;

select ok(not has_function_privilege('authenticated', f, 'execute') and has_function_privilege('service_role', f, 'execute'), f || ' is service-only')
from unnest(array['public.start_send(uuid)', 'public.end_send(uuid)', 'public.account_is_sending(uuid)']) f;
select is(public.start_send(gen_random_uuid()), null, 'a guessed claim sends nothing');

-- Deleted before it was sent
create temp table early as select pg_temp.claimed() as id;
select public.begin_tray_deletion(:'a', id) from early;
select is(pg_temp.send(id), null, 'a photo whose tray is being deleted is not sent') from early;
select pg_temp.remove(id) from early;
select public.settle_trays();
select ok(not public.tray_exists(id), 'and its deletion is confirmed at once') from early;

-- Deleted while being sent
create temp table during as select pg_temp.claimed() as id;
create temp table sent as select pg_temp.send(id) as ms from during;
select ok(ms between 13000 and 15000, 'a live photo may be sent, for what is left of its 15 seconds') from sent;
select is(pg_temp.send(id), null, 'once') from during;
select public.begin_tray_deletion(:'a', id) from during;
select pg_temp.remove(id) from during;
select public.settle_trays();
select ok(public.tray_exists(id), 'deletion is not confirmed while the photo is being sent') from during;
select pg_temp.done(id) from during;
select public.settle_trays();
select ok(not public.tray_exists(id), 'but is as soon as that ends') from during;

-- A worker that vanished
create temp table lost as select pg_temp.claimed() as id;
select pg_temp.send(id) from lost;
select public.begin_tray_deletion(:'a', id) from lost;
select pg_temp.remove(id) from lost;
update public.privacy_checks set sending_until = clock_timestamp() where tray_id = (select id from lost);
select public.settle_trays();
select ok(not public.tray_exists(id), 'a worker that never reports back holds nothing up after its time') from lost;

-- Too late to send
create temp table late as select pg_temp.claimed() as id;
update public.privacy_checks set started_at = clock_timestamp() - interval '15 seconds' where tray_id = (select id from late);
select is(pg_temp.send(id), null, 'nothing is sent after the 15 seconds') from late;
create temp table cutoff as select pg_temp.claimed() as id;
update public.trays set check_cutoff_at = clock_timestamp() + interval '2 seconds' where id = (select id from cutoff);
select ok(pg_temp.send(id) <= 2000, 'nor for longer than the photo may be kept') from cutoff;
select pg_temp.done(id) from cutoff;
create temp table past as select pg_temp.claimed() as id;
update public.trays set check_cutoff_at = clock_timestamp() where id = (select id from past);
select is(pg_temp.send(id), null, 'nor after its 24 hours') from past;

-- Account deletion
create temp table mine as select pg_temp.claimed() as id;
create temp table unsent as select pg_temp.claimed() as id;
select is(public.account_is_sending(:'a'), false, 'nothing is being sent');
select pg_temp.send(id) from mine;
select public.begin_account_deletion(:'a');
select is(public.account_is_sending(:'a'), true, 'a frozen account with a photo being sent has to wait');
select is(pg_temp.send(id), null, 'and cannot start another') from unsent;
select pg_temp.done(id) from mine;
select is(public.account_is_sending(:'a'), false, 'then it can be removed');
select pg_temp.done(id) from mine;
select ok((select sending_until <= clock_timestamp() from public.privacy_checks where tray_id = id), 'ending twice changes nothing') from mine;

-- A finished check leaves nothing in transit
update public.profiles set deleting_at = null;
delete from private.account_deletions;
create temp table normal as select pg_temp.claimed() as id;
select pg_temp.send(id) from normal;
select pg_temp.done(id) from normal;
select is(public.finish_check((select claim from public.privacy_checks where tray_id = id), 'safe', '{}', 'gemini-test', 1), 'safe', 'the usual order still passes a photo') from normal;
select is(private.is_sending(id), false, 'and leaves nothing being sent') from normal;
select * from finish();
rollback;
