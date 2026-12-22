-- Codex review 1: uploads with no clear answer, replays of deleted saves, and the scheduled sweep.
begin;
select plan(23);
delete from auth.users;
set local storage.allow_delete_query = 'true';
delete from storage.objects where bucket_id = 'tray-photos';
delete from private.photo_sweeper;
delete from net.http_request_queue;
insert into auth.users (id, email, email_confirmed_at, aud, role) values
  ('00000000-0000-0000-0000-0000000000a1', 'owner@example.test', now(), 'authenticated', 'authenticated');
insert into public.profiles (id, display_name, friend_code) values ('00000000-0000-0000-0000-0000000000a1', 'Alex', 'AAAA2222');
\set a '00000000-0000-0000-0000-0000000000a1'
create function pg_temp.reserve(p_key text) returns jsonb language sql as $$
  select public.reserve_tray('00000000-0000-0000-0000-0000000000a1', ('20000000-0000-0000-0000-0000000000' || p_key)::uuid, 'exam', current_date) $$;
create function pg_temp.put(p_tray uuid) returns void language sql as $$
  insert into storage.objects (bucket_id, name) values ('tray-photos', '00000000-0000-0000-0000-0000000000a1/' || p_tray || '.jpg') $$;
create function pg_temp.remove(p_tray uuid) returns void language sql as $$
  delete from storage.objects where bucket_id = 'tray-photos' and name like '%/' || p_tray || '.jpg' $$;

-- 1: an upload that timed out, while the account is deleted ------------------------------------------
create temp table hung as select (pg_temp.reserve('01') ->> 'tray_id')::uuid as id;
select is((select public.abandon_tray(id, false) from hung), true, 'an upload with no answer is abandoned');
select public.settle_trays();
select ok((select public.tray_exists(id) from hung), 'but its record stays, because the photo may still arrive');
select is(pg_temp.reserve('01') ->> 'status', 'reserved', 'the member can retry straight away');
select public.abandon_tray(id, true) from public.trays where status = 'uploading';
select public.settle_trays();
select is((select count(*)::int from public.trays), 1, 'one that Storage clearly refused is forgotten at once');
select public.begin_account_deletion(:'a');
select is((public.account_photos(:'a') ->> 'uploading')::boolean, true, 'account deletion waits for the first');
select pg_temp.put(id) from hung;
select is(jsonb_array_length(public.account_photos(:'a') -> 'paths'), 1, 'and finds the photo when it arrives late');
select pg_temp.remove(id) from hung;
update public.trays set created_at = now() - interval '11 minutes';
select is(public.account_photos(:'a'), '{"uploading":false,"paths":[]}'::jsonb, 'after ten minutes nothing stands in the way');
select public.settle_trays();
select is((select count(*)::int from public.trays), 0, 'and the record goes');
delete from private.account_deletions;
update public.profiles set deleting_at = null;

-- 3: save, delete, replay -------------------------------------------------------------------------
create temp table gone as select (pg_temp.reserve('03') ->> 'tray_id')::uuid as id;
select pg_temp.put(id) from gone;
select public.finish_tray(:'a', id) from gone;
select public.begin_tray_deletion(:'a', id) from gone;
select pg_temp.remove(id) from gone;
select public.settle_trays();
select is((select count(*)::int from public.trays), 0, 'the tray is fully deleted');
select is(pg_temp.reserve('03') ->> 'status', 'deleted', 'a late copy of its save is refused');
select is((select count(*)::int from public.trays), 0, 'and leaves nothing');
select is(pg_temp.reserve('04') ->> 'status', 'reserved', 'a new save is not affected');
select public.abandon_tray(id, true) from public.trays where status = 'uploading';
select public.settle_trays();
select is(pg_temp.reserve('04') ->> 'status', 'reserved', 'a save that never finished can be retried');
select public.abandon_tray(id, true) from public.trays where status = 'uploading';
select public.settle_trays();
select columns_are('private', 'deleted_saves', array['owner_id', 'save_key'], 'only the key is remembered');

-- 2: the scheduled sweep ---------------------------------------------------------------------------
select is((select schedule from cron.job where jobname = 'sweep-photos' and active), '*/5 * * * *', 'the sweep is scheduled every five minutes');
select public.register_photo_sweeper('http://example.test/');
select is(private.request_photo_sweep(), false, 'with nothing to remove it asks for nothing');
select pg_temp.put('30000000-0000-0000-0000-000000000001');
select is(private.request_photo_sweep(), true, 'with a stray photo it does');
select is((select url from net.http_request_queue), 'http://example.test/functions/v1/sweep-photos', 'at the address the functions registered');
select ok((select convert_from(body, 'utf8')::jsonb = jsonb_build_object('token', (select token from private.photo_sweeper)) from net.http_request_queue), 'sending the token and nothing else');
select is(public.claim_photo_sweep(gen_random_uuid()), false, 'a guessed token is refused');
create temp table tok as select token from private.photo_sweeper;
select is((select public.claim_photo_sweep(token) from tok), true, 'the real one works');
select is((select public.claim_photo_sweep(token) from tok), false, 'once');
select private.request_photo_sweep();
update private.photo_sweeper set token_expires_at = now() - interval '1 second';
select is((select public.claim_photo_sweep(token) from private.photo_sweeper), false, 'and not after it expires');
select * from finish();
rollback;
