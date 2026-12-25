-- trays and tray-photos: only the owner reads their own saved trays, and no client writes anything.
-- Friendships and blocks don't exist yet, so "stranger" stands for every other member here.
begin;
select plan(57);
delete from auth.users;
-- Local photos too, e.g. from Maestro runs. Rolled back like everything else.
set local storage.allow_delete_query = 'true';
delete from storage.objects where bucket_id = 'tray-photos';

insert into auth.users (id, email, email_confirmed_at, aud, role) values
  ('00000000-0000-0000-0000-0000000000a1', 'owner@example.test', now(), 'authenticated', 'authenticated'),
  ('00000000-0000-0000-0000-0000000000b2', 'stranger@example.test', now(), 'authenticated', 'authenticated');
insert into public.profiles (id, display_name, friend_code) values
  ('00000000-0000-0000-0000-0000000000a1', 'Alex', 'AAAA2222'),
  ('00000000-0000-0000-0000-0000000000b2', 'Bea', 'BBBB3333');
insert into public.trays (id, owner_id, save_key, procedure_category, tray_date) values
  ('10000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-0000000000a1', gen_random_uuid(), 'exam', '2026-12-20'),
  ('10000000-0000-0000-0000-000000000002', '00000000-0000-0000-0000-0000000000a1', gen_random_uuid(), 'endo', '2026-12-20'),
  ('10000000-0000-0000-0000-000000000003', '00000000-0000-0000-0000-0000000000a1', gen_random_uuid(), 'endo', '2026-12-20'),
  ('10000000-0000-0000-0000-000000000004', '00000000-0000-0000-0000-0000000000a1', gen_random_uuid(), 'endo', '2026-12-20');
insert into storage.objects (bucket_id, name) values
  ('tray-photos', '00000000-0000-0000-0000-0000000000a1/10000000-0000-0000-0000-000000000001.jpg'),
  ('tray-photos', '00000000-0000-0000-0000-0000000000a1/10000000-0000-0000-0000-000000000004.jpg');
update public.trays set status = 'checking', saved_at = now(), check_cutoff_at = now() + interval '24 hours' where id = '10000000-0000-0000-0000-000000000001';
update public.trays set status = 'deleting', saved_at = now(), check_cutoff_at = now() + interval '24 hours' where id = '10000000-0000-0000-0000-000000000003';
update public.trays set status = 'checking', saved_at = now() - interval '25 hours', check_cutoff_at = now() - interval '1 hour' where id = '10000000-0000-0000-0000-000000000004';

select ok((select relrowsecurity from pg_class where oid = 'public.trays'::regclass), 'RLS is on for trays');
select ok((select relrowsecurity from pg_class where oid = 'storage.objects'::regclass), 'RLS is on for stored photos');
select is((select public from storage.buckets where id = 'tray-photos'), false, 'the photo bucket is private');
select is((select file_size_limit from storage.buckets where id = 'tray-photos'), 1048576::bigint, 'photos are at most 1 MB');
select is((select allowed_mime_types from storage.buckets where id = 'tray-photos'), array['image/jpeg'], 'photos are JPEG only');
select is((select count(*)::int from pg_policies where schemaname = 'storage'), 0, 'no client has any storage policy');

select ok(relrowsecurity
    and not has_table_privilege('anon', oid, 'select, insert, update, delete')
    and not has_table_privilege('authenticated', oid, 'select, insert, update, delete')
    and not has_table_privilege('service_role', oid, 'select, insert, update, delete'), relname || ' is private')
from pg_class where oid in ('private.deleted_saves'::regclass, 'private.photo_sweeper'::regclass, 'private.replaced_trays'::regclass);
select ok(not has_function_privilege('authenticated', 'private.request_photo_sweep()', 'execute'), 'no member can start the scheduled sweep');

-- Service-only operations.
create temp table service_only (signature text);
insert into service_only values
  ('public.reserve_tray(uuid, uuid, text, date, uuid)'), ('public.finish_tray(uuid, uuid, text, text)'),
  ('public.abandon_tray(uuid)'), ('public.register_photo_sweeper(text)'), ('public.claim_photo_sweep(uuid)'), ('public.begin_tray_deletion(uuid, uuid)'), ('public.settle_trays()'),
  ('public.entry_leftovers(uuid, uuid)'), ('public.is_retakeable(uuid, uuid)'), ('public.tray_exists(uuid)'), ('public.photos_to_purge(integer)'), ('public.account_photos(uuid)'),
  ('public.viewable_photos(uuid, uuid[])'), ('public.is_known_client(text, text)'),
  ('public.claim_check(uuid)'), ('public.finish_check(uuid, text, text[], text, integer)');
select ok(not has_function_privilege('anon', signature, 'execute')
  and not has_function_privilege('authenticated', signature, 'execute')
  and has_function_privilege('service_role', signature, 'execute'), signature || ' is service-only') from service_only;

-- Signed out --------------------------------------------------------------------------------------
set local role anon;
set local request.jwt.claims to '{"role":"anon"}';
select throws_ok('select id from public.trays', '42501', null, 'signed out: cannot read trays');
select throws_ok($$insert into public.trays (owner_id, save_key, procedure_category, tray_date) values ('00000000-0000-0000-0000-0000000000a1', gen_random_uuid(), 'exam', '2026-12-20')$$, '42501', null, 'signed out: cannot add trays');
select throws_ok($$update public.trays set tray_date = '2026-01-01'$$, '42501', null, 'signed out: cannot change trays');
select throws_ok('delete from public.trays', '42501', null, 'signed out: cannot delete trays');
select throws_ok($$select public.my_log('2026-12-01')$$, '42501', null, 'signed out: cannot read totals');
select is_empty($$select 1 from storage.objects where bucket_id = 'tray-photos'$$, 'signed out: sees no stored photo');
select is_empty($$select 1 from storage.buckets$$, 'signed out: sees no bucket');
select throws_ok($$insert into storage.objects (bucket_id, name) values ('tray-photos', 'x.jpg')$$, '42501', null, 'signed out: cannot upload');
reset role;

-- Another member ----------------------------------------------------------------------------------
set local role authenticated;
set local request.jwt.claims to '{"sub":"00000000-0000-0000-0000-0000000000b2","role":"authenticated"}';
select is_empty('select id from public.trays', 'stranger: sees none of the owner''s trays');
select is_empty($$select id from public.trays where id = '10000000-0000-0000-0000-000000000001'$$, 'stranger: not even by ID');
select is((public.my_log('2026-12-01') ->> 'total')::int, 0, 'stranger: totals count only their own');
select is(public.my_log('2026-12-01') -> 'days', '[]'::jsonb, 'stranger: calendar shows nothing');
select is_empty($$select 1 from storage.objects where bucket_id = 'tray-photos'$$, 'stranger: sees no stored photo');
select throws_ok($$insert into storage.objects (bucket_id, name) values ('tray-photos', '00000000-0000-0000-0000-0000000000a1/x.jpg')$$, '42501', null, 'stranger: cannot upload into the owner''s folder');
select throws_ok('delete from public.trays', '42501', null, 'stranger: cannot delete trays');
reset role;
select is_empty($$select * from public.viewable_photos('00000000-0000-0000-0000-0000000000b2', array['10000000-0000-0000-0000-000000000001']::uuid[])$$, 'stranger: gets no link to the owner''s photo');
select is(public.begin_tray_deletion('00000000-0000-0000-0000-0000000000b2', '10000000-0000-0000-0000-000000000001'), null, 'stranger: cannot delete the owner''s tray');
select is(public.begin_tray_deletion('00000000-0000-0000-0000-0000000000b2', '10000000-0000-0000-0000-0000000000ff'), null, 'and gets the same answer for one that does not exist');
select is((select status::text from public.trays where id = '10000000-0000-0000-0000-000000000001'), 'checking', 'the owner''s tray is untouched');

-- Owner -------------------------------------------------------------------------------------------
set local role authenticated;
set local request.jwt.claims to '{"sub":"00000000-0000-0000-0000-0000000000a1","role":"authenticated"}';
select set_eq('select id from public.trays', $$values ('10000000-0000-0000-0000-000000000001'::uuid), ('10000000-0000-0000-0000-000000000004')$$, 'owner: sees saved trays, not ones being uploaded or deleted');
select throws_ok('select save_key from public.trays', '42501', null, 'owner: internal columns stay hidden');
select throws_ok($$insert into public.trays (owner_id, save_key, procedure_category, tray_date) values ('00000000-0000-0000-0000-0000000000a1', gen_random_uuid(), 'exam', '2026-12-20')$$, '42501', null, 'owner: cannot add a tray without going through save-tray');
select throws_ok($$update public.trays set check_cutoff_at = now() + interval '1 year'$$, '42501', null, 'owner: cannot move the cutoff');
select throws_ok('delete from public.trays', '42501', null, 'owner: cannot delete a row and leave its photo behind');
select is_empty($$select 1 from storage.objects where bucket_id = 'tray-photos'$$, 'owner: photos only through short-lived links');
select throws_ok($$insert into storage.objects (bucket_id, name) values ('tray-photos', '00000000-0000-0000-0000-0000000000a1/x.jpg')$$, '42501', null, 'owner: cannot upload around save-tray');
select throws_ok($$insert into storage.objects (bucket_id, name) values ('tray-photos', '00000000-0000-0000-0000-0000000000a1/10000000-0000-0000-0000-000000000002.jpg')$$, '42501', 'new row violates row-level security policy for table "objects"', 'owner: not even for a tray that is uploading');
reset role;
select results_eq($$select tray_id from public.viewable_photos('00000000-0000-0000-0000-0000000000a1', (select array_agg(id) from public.trays))$$,
  $$values ('10000000-0000-0000-0000-000000000001'::uuid)$$, 'owner: links only for a live photo inside its 24 hours');

-- Frozen account ----------------------------------------------------------------------------------
select public.begin_account_deletion('00000000-0000-0000-0000-0000000000a1');
set local role authenticated;
set local request.jwt.claims to '{"sub":"00000000-0000-0000-0000-0000000000a1","role":"authenticated"}';
select is_empty('select id from public.trays', 'frozen owner: sees nothing');
select is((public.my_log('2026-12-01') ->> 'total')::int, 0, 'frozen owner: no totals');
reset role;
select is_empty($$select * from public.viewable_photos('00000000-0000-0000-0000-0000000000a1', array['10000000-0000-0000-0000-000000000001']::uuid[])$$, 'frozen owner: no links');

select * from finish();
rollback;
