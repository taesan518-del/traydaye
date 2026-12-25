-- Overlapping privacy checks and clean-up, in two real sessions (see 09_deletion_race for how).
begin;
select plan(16);
create extension if not exists dblink with schema extensions;
create temp table c as
select gen_random_uuid() as u, gen_random_uuid() as t1, gen_random_uuid() as t2, gen_random_uuid() as t3,
  format('host=%s port=%s dbname=%s user=postgres password=postgres',
         host(inet_server_addr()), inet_server_port(), current_database()) as conninfo;
select extensions.dblink_connect(s, conninfo) from c, unnest(array['setup', 'a']) s;
create function pg_temp.q(p_conn text, p_sql text) returns text language sql as $$
  select r from extensions.dblink(p_conn, p_sql) as t(r text) $$;
create function pg_temp.listed(p_tray uuid) returns boolean language sql as $$
  select pg_temp.q('setup', format('select (count(*) > 0)::text from public.photos_to_purge(100) f where f like %L', '%/' || p_tray || '.jpg'))::boolean $$;
create function pg_temp.state(p_tray uuid) returns text language sql as $$
  select pg_temp.q('setup', format('select status::text from public.trays where id = %L', p_tray)) $$;
select extensions.dblink_exec('setup', format(
  $$insert into auth.users (id, email, email_confirmed_at, created_at, aud, role) values (%L, %L, now(), now(), 'authenticated', 'authenticated');
    insert into public.profiles (id, display_name, friend_code) values (%L, 'Cat', upper(translate(substr(%L, 1, 8), '01', 'YZ')));
    insert into public.trays (id, owner_id, save_key, procedure_category, tray_date) select x, %L, gen_random_uuid(), 'exam', current_date from unnest(array[%L, %L, %L]::uuid[]) x;
    insert into storage.objects (bucket_id, name) select 'tray-photos', owner_id || '/' || id || '.jpg' from public.trays where owner_id = %L$$,
  u, u || '@race.example.test', u, u, u, t1, t2, t3, u)) from c;
-- Being checked, with p_left of the 24 hours to go.
create function pg_temp.checking(p_tray uuid, p_left interval) returns void language sql as $$
  select extensions.dblink_exec('setup', format(
    $q$update public.trays set status = 'checking', saved_at = clock_timestamp() + %L - interval '24 hours', check_cutoff_at = clock_timestamp() + %L where id = %L;
       insert into public.privacy_checks (tray_id, attempt) values (%L, 1)$q$, p_left, p_left, p_tray, p_tray)) $$;

-- A safe result just before the cutoff, committed just after it ---------------------------------------
select pg_temp.checking(t1, interval '1 second') from c;
select extensions.dblink_exec('a', 'begin');
select pg_temp.q('a', format('select public.claim_check(claim) from public.privacy_checks where tray_id = %L', t1)) from c;
select is(pg_temp.q('a', format($$select public.finish_check(claim, 'safe', '{}', 'test', 1) from public.privacy_checks where tray_id = %L$$, t1)), 'safe', 'a photo passes just before its cutoff') from c;
select pg_sleep(1.2);
select ok(not pg_temp.listed(t1), 'the sweep leaves it alone while that is being committed') from c;
select extensions.dblink_exec('a', 'commit');
select is(pg_temp.state(t1), 'private', 'then it is kept') from c;
select ok(not pg_temp.listed(t1), 'and never listed for removal') from c;

-- The sweep first ----------------------------------------------------------------------------------
select pg_temp.checking(t2, interval '1 second') from c;
select pg_temp.q('a', format('select public.claim_check(claim) from public.privacy_checks where tray_id = %L', t2)) from c;
select pg_sleep(1.2);
select ok(pg_temp.listed(t2), 'a photo not checked by its cutoff is listed for removal') from c;
select is(pg_temp.q('a', format($$select public.finish_check(claim, 'safe', '{}', 'test', 1) from public.privacy_checks where tray_id = %L$$, t2)), null, 'and from then on it cannot pass') from c;
select is(pg_temp.state(t2), 'check_failed', 'it stays unchecked') from c;
select is(pg_temp.q('setup', format('select result::text from public.privacy_checks where tray_id = %L', t2)), 'timeout', 'its attempt is closed as a timeout') from c;

-- An overdue attempt claimed after the recovery job has noticed it, but before the job locks it --------
create function pg_temp.finish_query(p_conn text) returns text language plpgsql as $$
declare v text; begin
  select r into v from extensions.dblink_get_result(p_conn) as t(r text);
  perform r from extensions.dblink_get_result(p_conn) as t(r text);
  return v; end $$;
select pg_temp.checking(t3, interval '20 hours') from c;
select extensions.dblink_exec('setup', format($$update public.privacy_checks set started_at = clock_timestamp() - interval '16 seconds' where tray_id = %L$$, t3)) from c;
select extensions.dblink_exec('a', 'begin');
select isnt(pg_temp.q('a', format('select public.claim_check(claim) from public.privacy_checks where tray_id = %L', t3)), null, 'a late request can still start its check') from c;
select extensions.dblink_send_query('setup', 'select private.run_privacy_checks()::text');
select pg_sleep(0.3);
select is(extensions.dblink_is_busy('setup'), 1, 'the job has noticed the overdue attempt and waits for the tray');
select extensions.dblink_exec('a', 'commit');
select pg_temp.finish_query('setup');
select is(pg_temp.q('setup', format('select coalesce(result::text, %L) from public.privacy_checks where tray_id = %L', 'pending', t3)), 'pending', 'then sees that it was claimed and does not give up on it') from c;
select is(pg_temp.q('a', format($$select public.finish_check(claim, 'safe', '{}', 'test', 1) from public.privacy_checks where tray_id = %L$$, t3)), 'safe', 'so its result counts') from c;

-- No link that could outlast the cutoff
select pg_temp.q('setup', format($$with x as (update public.trays set status = 'check_failed', check_cutoff_at = now() + interval '119 seconds' where id = %L returning 1) select count(*)::text from x$$, t3)) from c;
select is(pg_temp.q('setup', format('select count(*)::text from public.viewable_photos(%L, array[%L]::uuid[])', u, t3)), '0', 'an unchecked photo gets no link in its last two minutes') from c;

-- A retry that is due while the account is being deleted ------------------------------------------------
select pg_temp.q('setup', format($$with x as (update public.trays set next_check_at = clock_timestamp(), check_cutoff_at = clock_timestamp() + interval '20 hours' where id = %L returning 1) select count(*)::text from x$$, t3)) from c;
select extensions.dblink_exec('a', 'begin');
select pg_temp.q('a', format('select public.begin_account_deletion(%L)::text', u)) from c;
select extensions.dblink_send_query('setup', 'select private.run_privacy_checks()::text');
select pg_sleep(0.3);
select is(extensions.dblink_is_busy('setup'), 1, 'a retry waits for an account deletion in progress');
select extensions.dblink_exec('a', 'commit');
select pg_temp.finish_query('setup');
select is(pg_temp.q('setup', format('select count(*)::text from public.privacy_checks where tray_id = %L', t3)), '1', 'and then does not start') from c;

select extensions.dblink_exec('setup', format($$begin; set local storage.allow_delete_query = 'true'; delete from storage.objects where bucket_id = 'tray-photos' and starts_with(name, %L); delete from auth.users where id = %L; commit$$, u, u)) from c;
select is(pg_temp.q('setup', format('select count(*)::text from public.trays where owner_id = %L', u)), '0', 'the test cleans up after itself') from c;
select extensions.dblink_disconnect(s) from unnest(array['setup', 'a']) s;
select * from finish();
rollback;
