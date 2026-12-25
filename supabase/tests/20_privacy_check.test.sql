-- The privacy check: nothing but a clear, timely safe result keeps a photo, and nobody but its owner
-- learns anything about it.
begin;
select plan(79);
delete from auth.users;
set local storage.allow_delete_query = 'true';
delete from storage.objects where bucket_id = 'tray-photos';
delete from private.photo_sweeper;
delete from net.http_request_queue;
insert into auth.users (id, email, email_confirmed_at, aud, role) values
  ('00000000-0000-0000-0000-0000000000a1', 'owner@example.test', now(), 'authenticated', 'authenticated'),
  ('00000000-0000-0000-0000-0000000000b2', 'stranger@example.test', now(), 'authenticated', 'authenticated');
insert into public.profiles (id, display_name, friend_code) values
  ('00000000-0000-0000-0000-0000000000a1', 'Alex', 'AAAA2222'),
  ('00000000-0000-0000-0000-0000000000b2', 'Bea', 'BBBB3333');
\set a '00000000-0000-0000-0000-0000000000a1'
\set b '00000000-0000-0000-0000-0000000000b2'

-- A saved tray with its photo, as save-tray leaves it.
create function pg_temp.saved() returns uuid language plpgsql as $$
declare v uuid; begin
  v := (public.reserve_tray('00000000-0000-0000-0000-0000000000a1', gen_random_uuid(), 'exam', current_date) ->> 'tray_id')::uuid;
  insert into storage.objects (bucket_id, name) values ('tray-photos', '00000000-0000-0000-0000-0000000000a1/' || v || '.jpg');
  if not public.finish_tray('00000000-0000-0000-0000-0000000000a1', v, '1.0.0', 'ios') then raise 'not saved'; end if;
  return v; end $$;
create function pg_temp.remove(p_tray uuid) returns void language sql as $$
  delete from storage.objects where bucket_id = 'tray-photos' and name like '%/' || p_tray || '.jpg' $$;
create function pg_temp.claim(p_tray uuid) returns uuid language sql as $$
  select claim from public.privacy_checks where tray_id = p_tray order by attempt desc limit 1 $$;
create function pg_temp.state(p_tray uuid) returns text language sql as $$
  select status::text from public.trays where id = p_tray $$;
-- Claims the pending attempt and gives it this result.
create function pg_temp.check_as(p_tray uuid, p_result text, p_reasons text[] default '{}') returns text language plpgsql as $$
begin
  perform public.claim_check(pg_temp.claim(p_tray));
  return public.finish_check(pg_temp.claim(p_tray), p_result, p_reasons, 'gemini-test', 900); end $$;
create function pg_temp.viewable(p_tray uuid) returns boolean language sql as $$
  select exists (select 1 from public.viewable_photos('00000000-0000-0000-0000-0000000000a1', array[p_tray])) $$;
create function pg_temp.purgeable(p_tray uuid) returns boolean language sql as $$
  select exists (select 1 from public.photos_to_purge(100) f where f like '%/' || p_tray || '.jpg') $$;

-- Access --------------------------------------------------------------------------------------------
select ok((select relrowsecurity from pg_class where oid = 'public.privacy_checks'::regclass), 'RLS is on for privacy_checks');
select ok(not has_function_privilege('authenticated', f, 'execute') and not has_function_privilege('anon', f, 'execute'), f || ' is internal')
from unnest(array['private.start_check(uuid)', 'private.run_privacy_checks()', 'private.photo_may_stay(public.trays, timestamptz)']) f;
select ok(not has_function_privilege('anon', 'public.mark_notices_seen(uuid[])', 'execute'), 'signed out: cannot mark notices');

-- A saved tray starts its own check ---------------------------------------------------------------
create temp table lost as select pg_temp.saved() as id;
select is((select count(*)::int from net.http_request_queue), 0, 'with no address registered nothing is sent, and the save still works');
select public.register_photo_sweeper('http://example.test');
create temp table safe as select pg_temp.saved() as id;
select is(pg_temp.state(id), 'checking', 'a saved tray is being checked') from safe;
select is((select url from net.http_request_queue), 'http://example.test/functions/v1/privacy-check', 'the check is requested in the same transaction');
select is((select convert_from(body, 'utf8')::jsonb from net.http_request_queue), jsonb_build_object('claim', pg_temp.claim(id)), 'sending the claim and nothing else') from safe;

-- Claims -------------------------------------------------------------------------------------------
select is(public.claim_check(gen_random_uuid()), null, 'a guessed claim gets nothing');
select is(public.finish_check(pg_temp.claim(id), 'safe', '{}', 'gemini-test', 1), null, 'a result without a claimed attempt is ignored') from safe;
select is(public.claim_check(pg_temp.claim(id)), :'a' || '/' || id || '.jpg', 'the real claim names the photo') from safe;
select is(public.claim_check(pg_temp.claim(id)), null, 'and works once') from safe;
select ok(pg_temp.viewable(id), 'the owner can see an unchecked photo inside its 24 hours') from safe;

-- Safe ---------------------------------------------------------------------------------------------
select is(public.finish_check(pg_temp.claim(id), 'safe', '{}', 'gemini-test', 900), 'safe', 'a clear safe result is recorded') from safe;
select is(pg_temp.state(id), 'private', 'and the tray stays private to its owner') from safe;
select is(public.finish_check(pg_temp.claim(id), 'unsafe', '{face}', 'gemini-test', 900), null, 'a second result for one attempt is ignored') from safe;
update public.trays set saved_at = now() - interval '30 days', check_cutoff_at = now() - interval '29 days' where id = (select id from safe);
select ok(not pg_temp.purgeable(id), 'a photo that passed is kept after 24 hours') from safe;
select public.settle_trays();
select private.run_privacy_checks();
select ok(pg_temp.viewable(id) and pg_temp.state(id) = 'private', 'and its owner can still see it') from safe;

-- Unsafe -------------------------------------------------------------------------------------------
create temp table bad as select pg_temp.saved() as id;
select is(pg_temp.check_as(id, 'unsafe', '{face,screen}'), 'unsafe', 'an unsafe result is recorded') from bad;
select is((select reasons::text from public.privacy_checks where tray_id = id), '{face,screen}', 'with its coded reasons') from bad;
select is((select blocked_for::text from public.trays t where t.id = bad.id), '{face,screen}', 'which the tray keeps for its owner') from bad;
select ok(not pg_temp.viewable(id), 'the photo loses its link at once') from bad;
select ok(pg_temp.purgeable(id), 'and is purged') from bad;
select public.settle_trays();
select is((select photo_purged_at from public.trays t where t.id = bad.id), null, 'it is not called deleted while the file exists') from bad;
select pg_temp.remove(id) from bad;
select public.settle_trays();
select is((select status || ' ' || purge_reason from public.trays t where t.id = bad.id), 'blocked unsafe', 'then it is, and the log entry stays') from bad;
select is(private.run_privacy_checks(), 0, 'and it is never checked again');

-- Errors, and answers that are not clear ----------------------------------------------------------
create temp table odd as select pg_temp.saved() as id, r, w from (values
  ('error', '{}'::text[]), ('safe', '{face}'), ('unsafe', '{}'), ('unsafe', '{something}'), ('maybe', '{}'), (null, null)) v(r, w);
select is(pg_temp.check_as(id, r, w), 'error', format('%s with %s counts as unchecked', coalesce(r, 'nothing'), coalesce(w::text, 'nothing'))) from odd;
select is((select count(*)::int from odd where pg_temp.state(id) = 'check_failed' and pg_temp.viewable(id)), 6, 'all stay private and visible to the owner');
select is((select count(*)::int from public.trays t join odd using (id) where t.next_check_at = t.saved_at + interval '1 minute'), 6, 'and are checked again a minute after saving');
delete from public.trays where id in (select id from odd);

-- Late results ------------------------------------------------------------------------------------
create temp table slow as select pg_temp.saved() as id;
select public.claim_check(pg_temp.claim(id)) from slow;
update public.privacy_checks set started_at = clock_timestamp() - interval '15 seconds' where tray_id = (select id from slow);
select is(public.finish_check(pg_temp.claim(id), 'safe', '{}', 'gemini-test', 15000), 'timeout', 'safe after 15 seconds is a timeout') from slow;
select is(pg_temp.state(id), 'check_failed', 'and the photo stays unchecked') from slow;
create temp table edge as select pg_temp.saved() as id;
select public.claim_check(pg_temp.claim(id)) from edge;
update public.trays set saved_at = now() - interval '24 hours', check_cutoff_at = now() where id = (select id from edge);
select is(public.finish_check(pg_temp.claim(id), 'safe', '{}', 'gemini-test', 100), 'timeout', 'safe at the 24-hour cutoff is refused') from edge;
select is((select next_check_at from public.trays t where t.id = edge.id), null, 'with no retry after the cutoff') from edge;
select ok(not pg_temp.viewable(id) and pg_temp.purgeable(id), 'its photo has no link and is purged') from edge;
select pg_temp.remove(id) from edge;
select public.settle_trays();
select is((select status || ' ' || purge_reason from public.trays t where t.id = edge.id), 'check_failed check_expired', 'and is recorded as unchecked') from edge;

-- A request that never arrives, and retries -----------------------------------------------------------
select is(private.run_privacy_checks(), 0, 'an attempt inside its 15 seconds is left alone');
update public.privacy_checks set started_at = clock_timestamp() - interval '16 seconds' where tray_id = (select id from lost);
select private.run_privacy_checks();
select is((select result::text from public.privacy_checks where tray_id = id), 'timeout', 'a lost request is recorded as a timeout') from lost;
select is(public.claim_check(pg_temp.claim(id)), null, 'and can no longer be claimed') from lost;
create function pg_temp.due(p_tray uuid) returns void language sql as $$
  update public.trays set next_check_at = clock_timestamp() where id = p_tray $$;
create temp table schedule (attempt int, wait interval);
insert into schedule values (2, '1 minute'), (3, '5 minutes'), (4, '15 minutes'), (5, '1 hour'), (6, '3 hours'), (7, '6 hours'), (8, '12 hours'), (9, '23 hours 45 minutes');
select is((select private.check_due_at(now(), attempt) - now()), wait, format('attempt %s is due %s after saving', attempt, wait)) from schedule;
create function pg_temp.fail_until(p_tray uuid, p_last int) returns int language plpgsql as $$
declare v int; begin
  loop
    select max(attempt) into v from public.privacy_checks where tray_id = p_tray;
    exit when v >= p_last;
    perform pg_temp.due(p_tray);
    perform private.run_privacy_checks();
    perform pg_temp.check_as(p_tray, 'error');
  end loop;
  return v; end $$;
select is(pg_temp.fail_until(id, 9), 9, 'nine attempts at most') from lost;
select is((select next_check_at from public.trays t where t.id = lost.id), null, 'then no more are planned') from lost;
select ok(pg_temp.viewable(id) and not pg_temp.purgeable(id), 'the photo still has the rest of its 24 hours') from lost;
create temp table later as select pg_temp.saved() as id;
select pg_temp.check_as(id, 'error') from later;
select pg_temp.due(id) from later;
select is(private.run_privacy_checks(), 1, 'a due retry starts');
select is(pg_temp.check_as(id, 'safe'), 'safe', 'and can pass') from later;
select is(pg_temp.state(id), 'private', 'which keeps the photo') from later;

-- Without any worker ---------------------------------------------------------------------------------
create temp table stalled as select pg_temp.saved() as id;
update public.trays set saved_at = now() - interval '25 hours', check_cutoff_at = now() - interval '1 hour' where id = (select id from stalled);
select ok(not pg_temp.viewable(id) and pg_temp.purgeable(id), 'if no check ever ran, the cutoff still holds') from stalled;
select is(public.claim_check(pg_temp.claim(id)), null, 'and it is too late to start one') from stalled;

-- Deleted while being checked -------------------------------------------------------------------------
create temp table gone as select pg_temp.saved() as id;
select public.claim_check(pg_temp.claim(id)) from gone;
select public.begin_tray_deletion(:'a', id) from gone;
select is(public.finish_check(pg_temp.claim(id), 'safe', '{}', 'gemini-test', 100), null, 'a result for a deleted tray is discarded') from gone;
select is(pg_temp.state(id), 'deleting', 'and the deletion goes on') from gone;
create temp table waiting as select pg_temp.saved() as id;
select pg_temp.check_as(id, 'error') from waiting;
select isnt(public.begin_tray_deletion(:'a', id), null, 'a tray waiting for a retry can be deleted') from waiting;
select isnt(public.begin_tray_deletion(:'a', id), null, 'and one that passed') from later;

-- The one-time notice -----------------------------------------------------------------------------------
create function pg_temp.unseen() returns int language sql as $$
  select count(*)::int from public.trays where photo_purged_at is not null and owner_notice_seen_at is null $$;
grant select on bad, safe to authenticated;
set local role authenticated;
set local request.jwt.claims to '{"sub":"00000000-0000-0000-0000-0000000000b2","role":"authenticated"}';
select throws_ok('select * from public.privacy_checks', '42501', null, 'another member: no check history');
select is(pg_temp.unseen(), 0, 'another member: sees no notice of the owner''s');
select is((select count(*)::int from public.trays where blocked_for <> '{}'), 0, 'another member: sees no reason either');
select throws_ok($$select public.finish_check(gen_random_uuid(), 'safe', '{}', 'x', 1)$$, '42501', null, 'no member can record a result');
select public.mark_notices_seen(array(select id from bad));
set local request.jwt.claims to '{"sub":"00000000-0000-0000-0000-0000000000a1","role":"authenticated"}';
select is(pg_temp.unseen(), 2, 'owner: two photos were deleted, and nobody else can dismiss that');
select is((select blocked_for::text from public.trays t join bad using (id)), '{face,screen}', 'owner: can see why');
select throws_ok('select * from public.privacy_checks', '42501', null, 'owner: not even their own claims');
select throws_ok($$update public.trays set status = 'private'$$, '42501', null, 'owner: cannot pass their own photo');
select public.mark_notices_seen(array(select id from bad));
select is(pg_temp.unseen(), 1, 'owner: a notice shows once');
create temp table seen as select owner_notice_seen_at as at from public.trays where owner_notice_seen_at is not null;
select public.mark_notices_seen(array(select id from bad));
select is((select owner_notice_seen_at from public.trays where owner_notice_seen_at is not null), (select at from seen), 'owner: and the time it was seen never changes');
select public.mark_notices_seen(array(select id from safe));
reset role;
select is((select owner_notice_seen_at from public.trays t where t.id = safe.id), null, 'a kept photo has no notice') from safe;
set local role anon;
set local request.jwt.claims to '{"role":"anon"}';
select throws_ok('select * from public.privacy_checks', '42501', null, 'signed out: no check history');
reset role;

-- A frozen account ---------------------------------------------------------------------------------
create temp table frozen as select pg_temp.saved() as id;
create temp table frozen_later as select pg_temp.saved() as id;
select public.claim_check(pg_temp.claim(id)) from frozen;
select pg_temp.check_as(id, 'error') from frozen_later;
select pg_temp.due(id) from frozen_later;
select public.begin_account_deletion(:'a');
select is(public.finish_check(pg_temp.claim(id), 'safe', '{}', 'gemini-test', 100), null, 'no result is recorded once the account is being deleted') from frozen;
select is(private.run_privacy_checks(), 0, 'and no retry starts');
select ok(pg_temp.purgeable(f.id) and pg_temp.purgeable(s.id), 'its photos are purged, checked or not') from frozen f, safe s;

select * from finish();
rollback;
