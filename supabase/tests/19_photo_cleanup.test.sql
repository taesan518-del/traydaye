-- Codex review 1: uploads with no clear answer, replays of deleted saves, and the scheduled sweep.
begin;
select plan(25);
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

-- 1: an upload that timed out but is still running somewhere ------------------------------------------
create temp table hung as select (pg_temp.reserve('01') ->> 'tray_id')::uuid as id;
select is((select public.abandon_tray(id) from hung), true, 'an upload with no answer is abandoned');
select throws_ok(format('select pg_temp.put(%L)', id), '42501', 'this tray is not accepting a photo', 'if it completes later it is refused') from hung;
select public.settle_trays();
select throws_ok(format('select pg_temp.put(%L)', id), '42501', 'this tray is not accepting a photo', 'also once its row is gone, however late') from hung;
select is(pg_temp.reserve('01') ->> 'status', 'reserved', 'the member can retry straight away');
select throws_ok($$select * from public.account_photos('00000000-0000-0000-0000-0000000000a1')$$, 'P0001', null, 'uploads of a live account are never closed');
select public.begin_account_deletion(:'a');
update private.account_deletions set requested_at = now() - interval '2 hours';
create temp table open_upload as select id from public.trays where status = 'uploading';
select is_empty($$select public.account_photos('00000000-0000-0000-0000-0000000000a1')$$, 'deleting the account finds no photo');
select throws_ok(format('select pg_temp.put(%L)', id), '42501', 'this tray is not accepting a photo', 'and closes the upload that was under way') from open_upload;
delete from private.account_deletions;
update public.profiles set deleting_at = null;
select public.settle_trays();

-- The scheduled clean-up of a stalled deletion closes uploads as well.
create temp table stalled as select (pg_temp.reserve('02') ->> 'tray_id')::uuid as id;
select pg_temp.put(id) from stalled;
select public.begin_account_deletion(:'a');
update private.account_deletions set requested_at = now() - interval '2 hours';
select private.cleanup_accounts();
select is((select status::text from public.trays where id = (select id from stalled)), 'deleting', 'the job closes an upload and keeps the account while its photo exists');
select pg_temp.remove(id) from stalled;
select private.cleanup_accounts();
select is((select count(*)::int from auth.users), 0, 'then removes the account');
insert into auth.users (id, email, email_confirmed_at, aud, role) values
  (:'a', 'owner@example.test', now(), 'authenticated', 'authenticated');
insert into public.profiles (id, display_name, friend_code) values (:'a', 'Alex', 'AAAA2222');

-- Review 2, finding 2: a retry just after the sweep retired a crashed upload.
create temp table crashed as select (pg_temp.reserve('05') ->> 'tray_id')::uuid as id;
update public.trays set created_at = now() - interval '6 minutes';
select public.photos_to_purge(100);
select is(pg_temp.reserve('05') ->> 'status', 'reserved', 'a save whose upload crashed can be retried, not mistaken for a deleted one');
delete from public.trays;

-- 3: save, delete, replay -------------------------------------------------------------------------
create temp table gone as select (pg_temp.reserve('03') ->> 'tray_id')::uuid as id;
select pg_temp.put(id) from gone;
select public.finish_tray(:'a', id, '1.0.0', 'ios') from gone;
select public.begin_tray_deletion(:'a', id) from gone;
select pg_temp.remove(id) from gone;
select public.settle_trays();
select is((select count(*)::int from public.trays), 0, 'the tray is fully deleted');
select is(pg_temp.reserve('03') ->> 'status', 'deleted', 'a late copy of its save is refused');
select is((select count(*)::int from public.trays), 0, 'and leaves nothing');
select is(pg_temp.reserve('04') ->> 'status', 'reserved', 'a new save is not affected');
select public.abandon_tray(id) from public.trays where status = 'uploading';
select public.settle_trays();
select is(pg_temp.reserve('04') ->> 'status', 'reserved', 'a save that never finished can be retried');
select public.abandon_tray(id) from public.trays where status = 'uploading';
select public.settle_trays();
select columns_are('private', 'deleted_saves', array['owner_id', 'save_key'], 'only the key is remembered');

-- 2: the scheduled sweep ---------------------------------------------------------------------------
select is((select schedule from cron.job where jobname = 'sweep-photos' and active), '*/5 * * * *', 'the sweep is scheduled every five minutes');
select public.register_photo_sweeper('http://example.test/');
select is(private.request_photo_sweep(), false, 'with nothing to remove it asks for nothing');
insert into public.trays (id, owner_id, save_key, procedure_category, tray_date) values ('30000000-0000-0000-0000-000000000001', :'a', gen_random_uuid(), 'exam', current_date);
select pg_temp.put('30000000-0000-0000-0000-000000000001');
delete from public.trays;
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
