-- Saving, retrying, deleting and purging trays, and account deletion with photos.
begin;
select plan(44);
delete from auth.users;
-- Local photos too, e.g. from Maestro runs. Rolled back like everything else.
set local storage.allow_delete_query = 'true';
delete from storage.objects where bucket_id = 'tray-photos';
insert into auth.users (id, email, email_confirmed_at, aud, role, created_at) values
  ('00000000-0000-0000-0000-0000000000a1', 'owner@example.test', now(), 'authenticated', 'authenticated', now()),
  ('00000000-0000-0000-0000-0000000000b2', 'other@example.test', now(), 'authenticated', 'authenticated', now()),
  ('00000000-0000-0000-0000-0000000000c3', 'unjoined@example.test', now(), 'authenticated', 'authenticated', now());
insert into public.profiles (id, display_name, friend_code) values
  ('00000000-0000-0000-0000-0000000000a1', 'Alex', 'AAAA2222'),
  ('00000000-0000-0000-0000-0000000000b2', 'Bea', 'BBBB3333');

-- Stands in for the Storage API: rolled back with everything else.
create function pg_temp.put(p_owner text, p_tray uuid) returns void language sql as $$
  insert into storage.objects (bucket_id, name) values ('tray-photos', p_owner || '/' || p_tray || '.jpg') $$;
create function pg_temp.remove(p_tray uuid) returns void language plpgsql as $$
begin
  perform set_config('storage.allow_delete_query', 'true', true);
  delete from storage.objects where bucket_id = 'tray-photos' and name like '%/' || p_tray || '.jpg';
end $$;
create function pg_temp.reserve(p_key text, p_date date default current_date, p_category text default 'exam') returns jsonb language sql as $$
  select public.reserve_tray('00000000-0000-0000-0000-0000000000a1', ('20000000-0000-0000-0000-0000000000' || p_key)::uuid, p_category, p_date) $$;
\set a '00000000-0000-0000-0000-0000000000a1'
\set b '00000000-0000-0000-0000-0000000000b2'

-- Who and what can be saved ----------------------------------------------------------------------
select is(public.reserve_tray('00000000-0000-0000-0000-0000000000c3', gen_random_uuid(), 'exam', current_date) ->> 'status', 'not_member', 'someone who has not joined cannot save');
select is(public.reserve_tray(gen_random_uuid(), gen_random_uuid(), 'exam', current_date) ->> 'status', 'not_member', 'nor an account that is gone');
select is(pg_temp.reserve('01', current_date, 'checkup') ->> 'status', 'invalid_category', 'unknown categories are refused');
select is(pg_temp.reserve('01', current_date, null) ->> 'status', 'invalid_category', 'and missing ones');
select is(pg_temp.reserve('01', current_date + 3) ->> 'status', 'invalid_date', 'a future day is refused');
select is(pg_temp.reserve('01', null) ->> 'status', 'invalid_date', 'and a missing one');
select is(pg_temp.reserve('02', (now() at time zone 'UTC' + interval '14 hours')::date) ->> 'status', 'reserved', 'today is accepted in the furthest-ahead time zone');
select is(pg_temp.reserve('03', '2019-05-01') ->> 'status', 'reserved', 'a past day is accepted');
select is((select count(*)::int from unnest(enum_range(null::public.tray_category))), 10, 'there are ten categories');

-- Saving -----------------------------------------------------------------------------------------
create temp table t as select (pg_temp.reserve('10') ->> 'tray_id')::uuid as id;
select is(pg_temp.reserve('10') ->> 'status', 'busy', 'the same save cannot run twice at once');
select is((select public.finish_tray(:'a', id, '1.0.0', 'ios') from t), false, 'a tray without a stored photo is not saved');
select pg_temp.put(:'a', id) from t;
select is((select public.finish_tray(:'b', id, '1.0.0', 'ios') from t), false, 'another member cannot finish it');
select is((select public.finish_tray(:'a', id, '1.0.0', 'ios') from t), true, 'with its photo it is saved');
select is((select check_cutoff_at - saved_at from public.trays where id = (select id from t)), interval '24 hours', 'the 24-hour cutoff is set');
select is(pg_temp.reserve('10'), (select jsonb_build_object('status', 'saved', 'tray_id', id) from t), 'repeating the save returns the same tray');
select is((select count(*)::int from public.trays where saved_at is not null), 1, 'and adds nothing');
select is((select public.abandon_tray(id) from t), false, 'a saved tray cannot be abandoned');
select is((select status::text from public.trays where id = (select id from t)), 'checking', 'and stays saved');

-- Half-finished uploads ----------------------------------------------------------------------------
create temp table dead as select (pg_temp.reserve('20') ->> 'tray_id')::uuid as id;
select pg_temp.put(:'a', id) from dead;
select is_empty($$select public.photos_to_purge(100)$$, 'an upload under way is left alone');
update public.trays set created_at = now() - interval '3 minutes' where id = (select id from dead);
select is((select public.finish_tray(:'a', id, '1.0.0', 'ios') from dead), false, 'an upload over two minutes old can no longer finish');
create temp table again as select (pg_temp.reserve('20') ->> 'tray_id')::uuid as id;
select isnt((select id from again), (select id from dead), 'a retry gets a fresh tray');
select results_eq('select public.photos_to_purge(100)', $$select '00000000-0000-0000-0000-0000000000a1/' || id || '.jpg' from dead$$, 'and the dead upload''s photo is purged');
select public.settle_trays();
select ok((select public.tray_exists(id) from dead), 'its row stays while the photo exists');
select pg_temp.remove(id) from dead;
select public.settle_trays();
select ok(not (select public.tray_exists(id) from dead), 'and goes once it is gone');
update public.trays set created_at = now() - interval '6 minutes' where id = (select id from again);
select public.photos_to_purge(100);
select public.settle_trays();
select ok(not (select public.tray_exists(id) from again), 'an abandoned reservation with no photo is removed');
-- A photo whose row vanished afterwards, as when San removes a user by hand.
insert into public.trays (id, owner_id, save_key, procedure_category, tray_date) values ('30000000-0000-0000-0000-000000000001', :'a', gen_random_uuid(), 'exam', current_date);
select pg_temp.put(:'a', '30000000-0000-0000-0000-000000000001');
delete from public.trays where id = '30000000-0000-0000-0000-000000000001';
select results_eq('select public.photos_to_purge(100)', $$values ('00000000-0000-0000-0000-0000000000a1/30000000-0000-0000-0000-000000000001.jpg')$$, 'a photo that outlives its row is still purged');
select pg_temp.remove('30000000-0000-0000-0000-000000000001');

-- Deleting a tray ----------------------------------------------------------------------------------
select is((select public.begin_tray_deletion(:'a', id) from t), (select '00000000-0000-0000-0000-0000000000a1/' || id || '.jpg' from t), 'deleting names the photo to remove');
select is_empty($$select * from public.viewable_photos('00000000-0000-0000-0000-0000000000a1', (select array_agg(id) from t))$$, 'no link once deletion starts');
select is(pg_temp.reserve('10') ->> 'status', 'deleted', 'repeating the original save does not bring it back');
select public.settle_trays();
select ok((select public.tray_exists(id) from t), 'if the photo could not be removed, the hidden row stays');
select results_eq('select public.photos_to_purge(100)', $$select '00000000-0000-0000-0000-0000000000a1/' || id || '.jpg' from t$$, 'and the sweep picks the photo up');
select isnt((select public.begin_tray_deletion(:'a', id) from t), null, 'a retry works');
select pg_temp.remove(id) from t;
select public.settle_trays();
select ok(not (select public.tray_exists(id) from t), 'the row goes after the photo');

-- 24 hours without a safe check ---------------------------------------------------------------------
create temp table old as select (pg_temp.reserve('40') ->> 'tray_id')::uuid as id;
select pg_temp.put(:'a', id) from old;
select public.finish_tray(:'a', id, '1.0.0', 'ios') from old;
select is_empty('select public.photos_to_purge(100)', 'a photo inside its 24 hours is kept');
update public.trays set saved_at = now() - interval '24 hours', check_cutoff_at = now() where id = (select id from old);
select results_eq('select public.photos_to_purge(100)', $$select '00000000-0000-0000-0000-0000000000a1/' || id || '.jpg' from old$$, 'at the cutoff it is purged');
select public.settle_trays();
select is((select photo_purged_at from public.trays where id = (select id from old)), null, 'not recorded as purged while it still exists');
select pg_temp.remove(id) from old;
select public.settle_trays();
select is((select status::text || ' ' || purge_reason::text from public.trays where id = (select id from old)), 'check_failed check_expired', 'then recorded, and the log entry is kept');
select isnt((select public.begin_tray_deletion(:'a', id) from old), null, 'an entry without a photo can still be deleted');
select public.settle_trays();
select ok(not (select public.tray_exists(id) from old), 'and goes');

-- Account deletion --------------------------------------------------------------------------------
create temp table mine as select (pg_temp.reserve('50') ->> 'tray_id')::uuid as id;
select pg_temp.put(:'a', id) from mine;
select public.finish_tray(:'a', id, '1.0.0', 'ios') from mine;
create temp table late as select (pg_temp.reserve('51') ->> 'tray_id')::uuid as id;
select public.begin_account_deletion(:'a');
select is(pg_temp.reserve('52') ->> 'status', 'not_member', 'a frozen account cannot start a save');
select pg_temp.put(:'a', id) from late;
select is((select public.finish_tray(:'a', id, '1.0.0', 'ios') from late), false, 'nor finish one already under way');
select is((select count(*)::int from public.account_photos(:'a')), 2, 'deletion finds the saved photo and the one from the upload under way');
update public.profiles set deleting_at = now() - interval '2 hours' where id = :'a';
update private.account_deletions set requested_at = now() - interval '2 hours' where user_id = :'a';
select private.cleanup_accounts();
select ok(exists (select 1 from auth.users where id = :'a'), 'cleanup keeps a stalled account while its photos exist');
select pg_temp.remove(id) from mine;
select pg_temp.remove(id) from late;
select private.cleanup_accounts();
select is((select count(*)::int from auth.users where id = :'a') + (select count(*)::int from public.trays where owner_id = :'a'), 0, 'and removes it and its trays once they are gone');

select * from finish();
rollback;
