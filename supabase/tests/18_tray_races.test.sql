-- Overlapping actions on trays, in two real sessions (see 09_deletion_race for how).
begin;
select plan(33);
create extension if not exists dblink with schema extensions;
create temp table c as
select gen_random_uuid() as u, gen_random_uuid() as v, gen_random_uuid() as k,
  format('host=%s port=%s dbname=%s user=postgres password=postgres',
         host(inet_server_addr()), inet_server_port(), current_database()) as conninfo;
select extensions.dblink_connect(s, conninfo) from c, unnest(array['setup', 'a', 'b']) s;
select extensions.dblink_exec('setup', format(
  $$insert into auth.users (id, email, email_confirmed_at, created_at, aud, role) select x, x || '@race.example.test', now(), now(), 'authenticated', 'authenticated' from unnest(array[%L, %L]::uuid[]) x;
    insert into public.profiles (id, display_name, friend_code) select x, 'Cat', upper(translate(substr(x::text, 1, 8), '01', 'YZ')) from unnest(array[%L, %L]::uuid[]) x$$, u, v, u, v)) from c;
create function pg_temp.q(p_conn text, p_sql text) returns text language sql as $$
  select r from extensions.dblink(p_conn, p_sql) as t(r text) $$;
create function pg_temp.finish_query(p_conn text) returns text language plpgsql as $$
declare v text; begin
  select r into v from extensions.dblink_get_result(p_conn) as t(r text);
  perform r from extensions.dblink_get_result(p_conn) as t(r text);
  return v; end $$;

-- The same save twice at once -----------------------------------------------------------------------
select extensions.dblink_exec('a', 'begin');
create temp table one as select pg_temp.q('a', format($$select public.reserve_tray(%L, %L, 'exam', current_date)::text$$, u, k))::jsonb as r from c;
select extensions.dblink_send_query('b', format($$select public.reserve_tray(%L, %L, 'exam', current_date)::text$$, u, k)) from c;
select pg_sleep(0.3);
select is(extensions.dblink_is_busy('b'), 1, 'a second copy of a save waits for the first');
select extensions.dblink_exec('a', 'commit');
select is(pg_temp.finish_query('b')::jsonb, '{"status":"busy"}'::jsonb, 'and is then told it is under way');
select is(pg_temp.q('setup', format('select count(*)::text from public.trays where owner_id = %L', u)), '1', 'one tray is reserved') from c;

-- Finishing a save while the account is being deleted: the deletion comes first ------------------
select extensions.dblink_exec('setup', format($$insert into storage.objects (bucket_id, name) values ('tray-photos', %L)$$, u || '/' || (r ->> 'tray_id') || '.jpg')) from c, one;
select extensions.dblink_exec('a', 'begin');
select pg_temp.q('a', format('select public.begin_account_deletion(%L)::text', u)) from c;
select extensions.dblink_send_query('b', format('select public.finish_tray(%L, %L, ''1.0.0'', ''ios'')::text', u, r ->> 'tray_id')) from c, one;
select pg_sleep(0.3);
select is(extensions.dblink_is_busy('b'), 1, 'a save waits for an account deletion in progress');
select extensions.dblink_exec('a', 'commit');
select is(pg_temp.finish_query('b'), 'false', 'and is then refused, so its photo is removed');

-- The save comes first ---------------------------------------------------------------------------
create temp table two as select pg_temp.q('setup', format($$select public.reserve_tray(%L, %L, 'exam', current_date)::text$$, v, k))::jsonb as r from c;
select extensions.dblink_exec('setup', format($$insert into storage.objects (bucket_id, name) values ('tray-photos', %L)$$, v || '/' || (r ->> 'tray_id') || '.jpg')) from c, two;
select extensions.dblink_exec('a', 'begin');
select is(pg_temp.q('a', format('select public.finish_tray(%L, %L, ''1.0.0'', ''ios'')::text', v, r ->> 'tray_id')), 'true', 'a save that starts first finishes') from c, two;
select extensions.dblink_send_query('b', format('select public.begin_account_deletion(%L)::text', v)) from c;
select pg_sleep(0.3);
select is(extensions.dblink_is_busy('b'), 1, 'the account deletion waits for it');
select extensions.dblink_exec('a', 'commit');
select pg_temp.finish_query('b');
select is(pg_temp.q('setup', format('select count(*)::text from public.account_photos(%L)', v)), '1', 'and then sees its photo to remove') from c;

-- An upload completing while its account is deleted. Storage records the photo in one transaction.
create temp table three as select gen_random_uuid() as t1, gen_random_uuid() as t2, gen_random_uuid() as w;
select extensions.dblink_exec('setup', format(
  $$insert into auth.users (id, email, email_confirmed_at, created_at, aud, role) values (%L, %L, now(), now(), 'authenticated', 'authenticated');
    insert into public.profiles (id, display_name, friend_code) values (%L, 'Cat', upper(translate(substr(%L, 1, 8), '01', 'YZ')));
    insert into public.trays (id, owner_id, save_key, procedure_category, tray_date) select x, %L, gen_random_uuid(), 'exam', current_date from unnest(array[%L, %L]::uuid[]) x$$, w, w || '@race.example.test', w, w, w, t1, t2)) from three;
select pg_temp.q('setup', format('select public.begin_account_deletion(%L)::text', w)) from three;
-- The upload first: it is recorded but not yet committed.
select extensions.dblink_exec('a', 'begin');
select extensions.dblink_exec('a', format($$insert into storage.objects (bucket_id, name) values ('tray-photos', %L)$$, w || '/' || t1 || '.jpg')) from three;
select extensions.dblink_send_query('b', format('select count(*)::text from public.account_photos(%L)', w)) from three;
select pg_sleep(0.3);
select is(extensions.dblink_is_busy('b'), 1, 'account deletion waits for an upload that is being recorded');
select extensions.dblink_exec('a', 'commit');
select is(pg_temp.finish_query('b'), '1', 'and then finds its photo');
select throws_ok(format($$select extensions.dblink_exec('setup', $q$insert into storage.objects (bucket_id, name) values ('tray-photos', %L)$q$)$$, w || '/' || t2 || '.jpg'), '42501', null, 'from then on no upload of that account can complete') from three;
select extensions.dblink_exec('setup', format($$begin; set local storage.allow_delete_query = 'true'; delete from storage.objects where bucket_id = 'tray-photos' and starts_with(name, %L); commit$$, w)) from three;
select is(pg_temp.q('setup', format('select count(*)::text from public.account_photos(%L)', w)), '0', 'so once the list is empty it stays empty') from three;
select extensions.dblink_exec('setup', format('delete from auth.users where id = %L', w)) from three;
select throws_ok(format($$select extensions.dblink_exec('setup', $q$insert into storage.objects (bucket_id, name) values ('tray-photos', %L)$q$)$$, w || '/' || t1 || '.jpg'), '42501', null, 'nor after the account is gone') from three;

-- One entry retaken on two phones at once -----------------------------------------------------------
create temp table four as select gen_random_uuid() as w, gen_random_uuid() as entry, gen_random_uuid() as r1, gen_random_uuid() as r2;
select extensions.dblink_exec('setup', format(
  $$insert into auth.users (id, email, email_confirmed_at, created_at, aud, role) values (%L, %L, now(), now(), 'authenticated', 'authenticated');
    insert into public.profiles (id, display_name, friend_code) values (%L, 'Cat', upper(translate(substr(%L, 1, 8), '01', 'YZ')));
    insert into public.trays (id, owner_id, save_key, procedure_category, tray_date, status, saved_at, check_cutoff_at, photo_purged_at, purge_reason)
      values (%L, %L, gen_random_uuid(), 'exam', current_date, 'blocked', now(), now() + interval '24 hours', now(), 'unsafe');
    insert into public.trays (id, owner_id, save_key, procedure_category, tray_date, retake_of) select x, %L, gen_random_uuid(), 'exam', current_date, %L from unnest(array[%L, %L]::uuid[]) x;
    insert into storage.objects (bucket_id, name) select 'tray-photos', %L || '/' || x || '.jpg' from unnest(array[%L, %L]) x$$,
  w, w || '@race.example.test', w, w, entry, w, w, entry, r1, r2, w, r1, r2)) from four;
select extensions.dblink_exec('a', 'begin');
select is(pg_temp.q('a', format('select public.finish_tray(%L, %L, ''1.0.0'', ''ios'')::text', w, r1)), 'true', 'the first retake of an entry is saved') from four;
select extensions.dblink_send_query('b', format('select public.finish_tray(%L, %L, ''1.0.0'', ''ios'')::text', w, r2)) from four;
select pg_sleep(0.3);
select is(extensions.dblink_is_busy('b'), 1, 'a second one waits');
select extensions.dblink_exec('a', 'commit');
select is(pg_temp.finish_query('b'), 'false', 'and is refused, so its photo is removed');
select is(pg_temp.q('setup', format('select count(*)::text from public.trays where owner_id = %L and saved_at is not null and status <> ''deleting''', w)), '1', 'the entry is there once') from four;

-- Deleted by its old ID on one phone while the other is saving a retake of it: r3 replaces r1
create temp table five as select w, r1, gen_random_uuid() as r3, gen_random_uuid() as r4 from four;
select extensions.dblink_exec('setup', format(
  $$update public.trays set status = 'blocked', photo_purged_at = now(), purge_reason = 'unsafe' where id = %L;
    insert into public.trays (id, owner_id, save_key, procedure_category, tray_date, retake_of) select x, %L, gen_random_uuid(), 'exam', current_date, %L from unnest(array[%L, %L]::uuid[]) x;
    insert into storage.objects (bucket_id, name) select 'tray-photos', %L || '/' || x || '.jpg' from unnest(array[%L, %L]) x$$, r1, w, r1, r3, r4, w, r3, r4)) from five;
select extensions.dblink_exec('a', 'begin');
select is(pg_temp.q('a', format('select public.finish_tray(%L, %L, ''1.0.0'', ''ios'')::text', w, r3)), 'true', 'a retake is being saved') from five;
select extensions.dblink_send_query('b', format('select public.begin_tray_deletion(%L, %L)', w, r1)) from five;
select pg_sleep(0.3);
select is(extensions.dblink_is_busy('b'), 1, 'a deletion by the old ID waits for it');
select extensions.dblink_exec('a', 'commit');
select is(pg_temp.finish_query('b'), w || '/' || r3 || '.jpg', 'and then deletes the new photo, not just the old one') from five;
select is(pg_temp.q('setup', format('select count(*)::text from public.trays where owner_id = %L and saved_at is not null and status <> ''deleting''', w)), '0', 'so the entry is gone') from five;
-- The deletion first
select extensions.dblink_exec('setup', format($$update public.trays set status = 'blocked', photo_purged_at = now(), purge_reason = 'unsafe' where id = %L; update public.trays set retake_of = %L where id = %L$$, r3, r3, r4)) from five;
select extensions.dblink_exec('a', 'begin');
select pg_temp.q('a', format('select public.begin_tray_deletion(%L, %L)', w, r1)) from five;
select extensions.dblink_send_query('b', format('select public.finish_tray(%L, %L, ''1.0.0'', ''ios'')::text', w, r4)) from five;
select pg_sleep(0.3);
select extensions.dblink_exec('a', 'commit');
select is(pg_temp.finish_query('b'), 'false', 'a retake that comes after the deletion is refused');
select is(pg_temp.q('setup', format('select count(*)::text from public.trays where owner_id = %L and saved_at is not null and status <> ''deleting''', w)), '0', 'and brings nothing back') from five;
select extensions.dblink_exec('setup', format($$begin; set local storage.allow_delete_query = 'true'; delete from storage.objects where bucket_id = 'tray-photos' and starts_with(name, %L); delete from auth.users where id = %L; commit$$, w, w)) from four;

-- An entry deleted on one phone while another starts, uploads or saves a retake of it (Codex review 6)
create temp table six as select gen_random_uuid() as w, gen_random_uuid() as e1, gen_random_uuid() as e2, gen_random_uuid() as e3, gen_random_uuid() as r3, gen_random_uuid() as e4, gen_random_uuid() as r4;
select extensions.dblink_exec('setup', format(
  $$insert into auth.users (id, email, email_confirmed_at, created_at, aud, role) values (%L, %L, now(), now(), 'authenticated', 'authenticated');
    insert into public.profiles (id, display_name, friend_code) values (%L, 'Cat', upper(translate(substr(%L, 1, 8), '01', 'YZ')));
    insert into public.trays (id, owner_id, save_key, procedure_category, tray_date, status, saved_at, check_cutoff_at, photo_purged_at, purge_reason)
      select x, %L, gen_random_uuid(), 'exam', current_date, 'blocked', now(), now() + interval '24 hours', now(), 'unsafe' from unnest(array[%L, %L, %L, %L]::uuid[]) x;
    insert into public.trays (id, owner_id, save_key, procedure_category, tray_date, retake_of) values
      (%L, %L, gen_random_uuid(), 'exam', current_date, %L), (%L, %L, gen_random_uuid(), 'exam', current_date, %L);
    insert into storage.objects (bucket_id, name) values ('tray-photos', %L)$$,
  w, w || '@race.example.test', w, w, w, e1, e2, e3, e4, r3, w, e3, r4, w, e4, w || '/' || r4 || '.jpg')) from six;
-- The retake starts first
select extensions.dblink_exec('a', 'begin');
select is(pg_temp.q('a', format('select public.reserve_tray(%L, gen_random_uuid(), ''exam'', current_date, %L) ->> ''status''', w, e1)), 'reserved', 'a retake is starting') from six;
select extensions.dblink_send_query('b', format('select public.begin_tray_deletion(%L, %L)', w, e1)) from six;
select pg_sleep(0.3);
select is(extensions.dblink_is_busy('b'), 1, 'the deletion of its entry waits for it');
select extensions.dblink_exec('a', 'commit');
select pg_temp.finish_query('b');
select is(pg_temp.q('setup', format('select string_agg(status::text, '','') from public.trays where retake_of = %L', e1)), 'deleting', 'and then ends it') from six;
-- The deletion first
select extensions.dblink_exec('a', 'begin');
select pg_temp.q('a', format('select public.begin_tray_deletion(%L, %L)', w, e2)) from six;
select extensions.dblink_send_query('b', format('select public.reserve_tray(%L, gen_random_uuid(), ''exam'', current_date, %L) ->> ''status''', w, e2)) from six;
select pg_sleep(0.3);
select is(extensions.dblink_is_busy('b'), 1, 'a retake started during a deletion waits');
select extensions.dblink_exec('a', 'commit');
select is(pg_temp.finish_query('b'), 'not_retakeable', 'and is refused');
-- While its photo is being recorded
select extensions.dblink_exec('a', 'begin');
select extensions.dblink_exec('a', format($$insert into storage.objects (bucket_id, name) values ('tray-photos', %L)$$, w || '/' || r3 || '.jpg')) from six;
select extensions.dblink_send_query('b', format('select public.begin_tray_deletion(%L, %L)', w, e3)) from six;
select pg_sleep(0.3);
select is(extensions.dblink_is_busy('b'), 1, 'the deletion waits for a photo that is being recorded');
select extensions.dblink_exec('a', 'commit');
select pg_temp.finish_query('b');
select is(pg_temp.q('setup', format('select string_agg(f, '','') from public.entry_leftovers(%L, %L) f where f like ''%%%s%%''', w, e3, r3)), w || '/' || r3 || '.jpg', 'and then has it to remove') from six;
-- While it is being saved: the deletion holds the entry, so the save must wait without a deadlock
select extensions.dblink_exec('a', 'begin');
select pg_temp.q('a', format('select id::text from public.trays where id = %L for update', e4)) from six;
select extensions.dblink_send_query('b', format('select public.finish_tray(%L, %L, ''1.0.0'', ''ios'')::text', w, r4)) from six;
select pg_sleep(0.3);
select pg_temp.q('a', format('select public.begin_tray_deletion(%L, %L)', w, e4)) from six;
select extensions.dblink_exec('a', 'commit');
select is(pg_temp.finish_query('b'), 'false', 'a save that meets a deletion half-way is refused');
select is(pg_temp.q('setup', format('select count(*)::text from public.trays where owner_id = %L and status <> ''deleting''', w)), '0', 'and all four entries are gone') from six;
select extensions.dblink_exec('setup', format($$begin; set local storage.allow_delete_query = 'true'; delete from storage.objects where bucket_id = 'tray-photos' and starts_with(name, %L); delete from auth.users where id = %L; commit$$, w, w)) from six;

select extensions.dblink_exec('setup', format($$begin; set local storage.allow_delete_query = 'true'; delete from storage.objects where bucket_id = 'tray-photos' and (starts_with(name, %L) or starts_with(name, %L)); delete from auth.users where id in (%L, %L); commit$$, u, v, u, v)) from c;
select is(pg_temp.q('setup', format('select count(*)::text from public.trays where owner_id in (%L, %L)', u, v)), '0', 'the test cleans up after itself') from c;
select extensions.dblink_disconnect(s) from unnest(array['setup', 'a', 'b']) s;
select * from finish();
rollback;
