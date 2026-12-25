-- Retake: the new photo takes over the entry whose photo was deleted, and gets a full check itself.
begin;
select plan(88);
delete from auth.users;
set local storage.allow_delete_query = 'true';
delete from storage.objects where bucket_id = 'tray-photos';
insert into auth.users (id, email, email_confirmed_at, aud, role) values
  ('00000000-0000-0000-0000-0000000000a1', 'owner@example.test', now(), 'authenticated', 'authenticated'),
  ('00000000-0000-0000-0000-0000000000b2', 'stranger@example.test', now(), 'authenticated', 'authenticated');
insert into public.profiles (id, display_name, friend_code) values
  ('00000000-0000-0000-0000-0000000000a1', 'Alex', 'AAAA2222'),
  ('00000000-0000-0000-0000-0000000000b2', 'Bea', 'BBBB3333');
\set a '00000000-0000-0000-0000-0000000000a1'
\set b '00000000-0000-0000-0000-0000000000b2'

create function pg_temp.key(p int) returns uuid language sql as $$ select ('20000000-0000-0000-0000-0000000000' || p)::uuid $$;
create function pg_temp.reserve(p_key int, p_of uuid default null, p_category text default 'exam', p_date date default current_date) returns jsonb language sql as $$
  select public.reserve_tray('00000000-0000-0000-0000-0000000000a1', pg_temp.key(p_key), p_category, p_date, p_of) $$;
create function pg_temp.put(p_tray uuid) returns void language sql as $$
  insert into storage.objects (bucket_id, name) values ('tray-photos', '00000000-0000-0000-0000-0000000000a1/' || p_tray || '.jpg') $$;
create function pg_temp.remove(p_tray uuid) returns void language sql as $$
  delete from storage.objects where bucket_id = 'tray-photos' and name like '%/' || p_tray || '.jpg' $$;
create function pg_temp.finish(p_tray uuid) returns boolean language sql as $$
  select public.finish_tray('00000000-0000-0000-0000-0000000000a1', p_tray, '1.0.0', 'ios') $$;
create function pg_temp.save(p_key int, p_of uuid default null, p_category text default 'exam', p_date date default current_date) returns uuid language plpgsql as $$
declare v uuid := (pg_temp.reserve(p_key, p_of, p_category, p_date) ->> 'tray_id')::uuid; begin
  perform pg_temp.put(v);
  if not pg_temp.finish(v) then raise 'not saved'; end if;
  return v; end $$;
create function pg_temp.check_as(p_tray uuid, p_result text, p_reasons text[] default '{}') returns text language plpgsql as $$
declare v uuid; begin
  select claim into v from public.privacy_checks where tray_id = p_tray order by attempt desc limit 1;
  perform public.claim_check(v);
  return public.finish_check(v, p_result, p_reasons, 'gemini-test', 900); end $$;
-- An entry whose photo failed its check, logged three hours ago for an earlier day.
create function pg_temp.blocked(p_key int, p_category text default 'endo') returns uuid language plpgsql as $$
declare v uuid := pg_temp.save(p_key, null, p_category, '2026-12-01'); begin
  update public.trays set saved_at = now() - interval '3 hours', check_cutoff_at = now() + interval '21 hours' where id = v;
  perform pg_temp.check_as(v, 'unsafe', '{screen}');
  perform pg_temp.remove(v);
  perform public.settle_trays();
  return v; end $$;
create function pg_temp.mine() returns jsonb language plpgsql as $$
declare r jsonb; begin
  set local role authenticated;
  set local request.jwt.claims to '{"sub":"00000000-0000-0000-0000-0000000000a1","role":"authenticated"}';
  r := public.my_log('2026-12-01'); reset role; return r; end $$;
create function pg_temp.row_of(p_tray uuid) returns jsonb language sql as $$
  select to_jsonb(t) from public.trays t where t.id = p_tray $$;

select ok(not has_function_privilege('authenticated', 'private.can_retake(public.trays)', 'execute'), 'members cannot call the retake rule');
select ok(not has_column_privilege('authenticated', 'public.trays', 'retake_of', 'select'), 'or read what an upload is for');

-- What can be retaken ----------------------------------------------------------------------------
create temp table old as select pg_temp.blocked(10) as id;
create temp table waiting as select pg_temp.save(11) as id;
select is(pg_temp.reserve(50, id) ->> 'status', 'not_retakeable', 'not a photo that is waiting for its check') from waiting;
select is(pg_temp.check_as(id, 'error'), 'error', 'whose check then fails') from waiting;
select is(pg_temp.reserve(50, id) ->> 'status', 'not_retakeable', 'nor one waiting for a retry') from waiting;
update public.trays set next_check_at = now() - interval '1 second' where id = (select id from waiting);
select private.run_privacy_checks();
select is(pg_temp.check_as(id, 'safe'), 'safe', 'it passes') from waiting;
select is(pg_temp.reserve(50, id) ->> 'status', 'not_retakeable', 'nor one that passed') from waiting;
select is(pg_temp.reserve(50, gen_random_uuid()) ->> 'status', 'not_retakeable', 'nor a tray that does not exist');
select is(public.reserve_tray(:'b', pg_temp.key(50), 'exam', current_date, id) ->> 'status', 'not_retakeable', 'nor another member''s, with the same answer') from old;
select is((select count(*)::int from public.trays where save_key = pg_temp.key(50)), 0, 'and none of those leaves anything behind');

-- Until it is saved, nothing changes ------------------------------------------------------------------
create temp table before as select pg_temp.row_of(id) as r, pg_temp.mine() as log from old;
create temp table cancelled as select (pg_temp.reserve(51, id) ->> 'tray_id')::uuid as id from old;
select is(pg_temp.row_of(old.id), before.r, 'an upload under way leaves the entry as it was') from old, before;
select is(pg_temp.mine(), log, 'and the log') from before;
select is(pg_temp.finish(id), false, 'without a photo it is not saved') from cancelled;
select is(public.abandon_tray(id), true, 'a retake that fails is dropped') from cancelled;
select public.settle_trays();
select is(pg_temp.row_of(cancelled.id), null, 'completely') from cancelled;
select is(pg_temp.row_of(old.id), before.r, 'and the entry is still as it was') from old, before;
select is((select count(*)::int from public.trays where id = (select id from old) and photo_purged_at is not null and owner_notice_seen_at is null), 1, 'with its notice still to be read');

-- Saving it ----------------------------------------------------------------------------------------------
create temp table fresh as select (pg_temp.reserve(52, id, 'kids', current_date) ->> 'tray_id')::uuid as id from old;
select pg_temp.put(id) from fresh;
create temp table event as select event_id, log_id, occurred_at from public.analytics_delivery where tray_id = (select id from old);
select is(pg_temp.finish(id), true, 'with its photo the retake is saved') from fresh;
select is(t.tray_date, date '2026-12-01', 'on the entry''s day, whatever the app sent') from public.trays t join fresh using (id);
select is(t.procedure_category::text, 'endo', 'and in its category') from public.trays t join fresh using (id);
select is(t.saved_at, now() - interval '3 hours', 'at its original time') from public.trays t join fresh using (id);
select is(t.check_cutoff_at, now() + interval '24 hours', 'the new photo has its own 24 hours') from public.trays t join fresh using (id);
select is(t.status::text, 'checking', 'is unchecked') from public.trays t join fresh using (id);
select ok(t.blocked_for = '{}' and t.photo_purged_at is null and t.owner_notice_seen_at is null and t.retake_of is null, 'and takes nothing else from the first photo') from public.trays t join fresh using (id);
select is((select array_agg(attempt || ':' || coalesce(result::text, 'pending')) from public.privacy_checks where tray_id = (select id from fresh)), array['1:pending'], 'its check starts at the first attempt');
select is(pg_temp.mine() -> 'total', log -> 'total', 'the entry is counted once') from before;
select is(pg_temp.mine() -> 'weeks', log -> 'weeks', 'and its week') from before;
select is(pg_temp.mine() -> 'categories', log -> 'categories', 'and its category') from before;
select is((select d from jsonb_array_elements(pg_temp.mine() -> 'days') d where d ->> 'date' = '2026-12-01'),
  jsonb_build_object('date', '2026-12-01', 'count', 1, 'latest', id), 'the calendar shows the new photo') from fresh;
select results_eq($$select event_id, log_id, occurred_at from public.analytics_delivery where event = 'log' and tray_id = (select id from fresh)$$, 'select * from event', 'the entry keeps its one log event');
select is((select count(*)::int from public.analytics_delivery where event = 'log' and actor_id = :'a'), 2, 'and there is no second one');
select is((select count(*)::int from public.viewable_photos(:'a', array[(select id from old)])), 0, 'the first tray is gone from the log');
select public.settle_trays();
select is(pg_temp.row_of(id), null, 'and from the database') from old;

-- Repeats ------------------------------------------------------------------------------------------------
select is(pg_temp.reserve(52, id), (select jsonb_build_object('status', 'saved', 'tray_id', id) from fresh), 'repeating a retake whose answer was lost finds it saved') from old;
select is(pg_temp.reserve(53, id) ->> 'status', 'not_retakeable', 'the entry cannot be retaken twice at its old address') from old;
select is(pg_temp.reserve(10) ->> 'status', 'deleted', 'and a late copy of the first save adds nothing');

-- The new photo gets the whole check ---------------------------------------------------------------------
select is(pg_temp.check_as(id, 'error'), 'error', 'its first check fails') from fresh;
select is(t.next_check_at, t.check_cutoff_at - interval '24 hours' + interval '1 minute', 'the next is a minute after the retake, not after the entry') from public.trays t join fresh using (id);
select is(pg_temp.reserve(54, id) ->> 'status', 'not_retakeable', 'it cannot be retaken while it waits') from fresh;
update public.trays set next_check_at = now() - interval '1 second' where id = (select id from fresh);
select private.run_privacy_checks();
select is(pg_temp.check_as(id, 'unsafe', '{face}'), 'unsafe', 'a second bad photo fails too') from fresh;
select results_eq('select public.photos_to_purge(100)', $$select '00000000-0000-0000-0000-0000000000a1/' || id || '.jpg' from fresh$$, 'and is purged');
create temp table again as select pg_temp.save(55, id) as id from fresh;
select is(pg_temp.row_of(id) ->> 'status', 'deleting', 'the entry can be retaken again, even before that photo is gone') from fresh;
select public.settle_trays();
select isnt(pg_temp.row_of(id), null, 'whose row stays until it is') from fresh;
select results_eq('select public.photos_to_purge(100)', $$select '00000000-0000-0000-0000-0000000000a1/' || id || '.jpg' from fresh$$, 'the bad photo is still purged, and only that one');
select is(t.saved_at, now() - interval '3 hours', 'the time is still the first one') from public.trays t join again using (id);
select is(pg_temp.check_as(id, 'safe'), 'safe', 'a good photo passes') from again;
select is(pg_temp.mine() -> 'total', log -> 'total', 'and the entry is still counted once') from before;

-- An entry whose photo was never checked -------------------------------------------------------------------
create temp table expired as select pg_temp.save(60, null, 'kids', '2026-12-02') as id;
update public.trays set saved_at = now() - interval '25 hours', check_cutoff_at = now() - interval '1 hour' where id = (select id from expired);
create temp table rescued as select pg_temp.save(61, id) as id from expired;
select is(pg_temp.check_as(id, 'safe'), null, 'past its cutoff a photo can be retaken, and can then never pass') from expired;
select is(t.saved_at, now() - interval '25 hours', 'an old entry keeps its time') from public.trays t join rescued using (id);
select ok(t.check_cutoff_at = now() + interval '24 hours' and t.status = 'checking', 'and its new photo is not expired') from public.trays t join rescued using (id);

-- The entry goes during the upload --------------------------------------------------------------------------
create temp table doomed as select pg_temp.blocked(70) as id;
create temp table late as select (pg_temp.reserve(71, id) ->> 'tray_id')::uuid as id from doomed;
select pg_temp.put(id) from late;
select public.begin_tray_deletion(:'a', id) from doomed;
select is(pg_temp.finish(id), false, 'a retake of an entry deleted meanwhile is refused') from late;
select is(public.abandon_tray(id), true, 'and its photo removed') from late;
select is(pg_temp.reserve(71, id) ->> 'status', 'not_retakeable', 'trying again does not bring the entry back') from doomed;

-- A retake that is itself deleted, and then repeated
create temp table base as select pg_temp.blocked(80) as id;
create temp table gone as select pg_temp.save(81, id) as id from base;
select public.begin_tray_deletion(:'a', id) from gone;
select pg_temp.remove(id) from gone;
select public.settle_trays();
select is(pg_temp.reserve(81, id) ->> 'status', 'deleted', 'a late copy of a deleted retake adds nothing') from base;
select is((select count(*)::int from public.trays where tray_date = '2026-12-01' and status <> 'deleting'), 1, 'and brings nothing back');

-- An attempt that died part-way
create temp table stuck as select pg_temp.blocked(90) as id;
create temp table dead as select (pg_temp.reserve(91, id) ->> 'tray_id')::uuid as id from stuck;
select is(pg_temp.reserve(91, id) ->> 'status', 'busy', 'the same retake cannot run twice at once') from stuck;
update public.trays set created_at = now() - interval '3 minutes' where id = (select id from dead);
select is(pg_temp.reserve(91, id) ->> 'status', 'reserved', 'but starts again after one that died') from stuck;
select is((select retake_of from public.trays where save_key = pg_temp.key(91)), id, 'for the same entry') from stuck;
select throws_ok($$update public.trays set retake_of = gen_random_uuid() where status = 'private'$$, '23514', null, 'a saved tray is never a pending retake');

-- Deleting by an ID from before a retake (Codex review 5, finding 3) ------------------------------------
create function pg_temp.left(p_tray uuid) returns text[] language sql as $$
  select coalesce(array_agg(split_part(split_part(f, '/', 2), '.', 1) order by f), '{}') from public.entry_leftovers('00000000-0000-0000-0000-0000000000a1', p_tray) f $$;
create temp table v1 as select pg_temp.blocked(40) as id;
create temp table v2 as select pg_temp.save(41, id) as id from v1;
select public.settle_trays();
select is(pg_temp.row_of(id), null, 'the first version is gone from the database') from v1;
create temp table total_before as select (pg_temp.mine() ->> 'total')::int as n;
select is(public.begin_tray_deletion(:'b', id), null, 'another member cannot delete the entry by its old ID') from v1;
select is(public.begin_tray_deletion(:'a', v1.id), :'a' || '/' || v2.id || '.jpg', 'its owner can: the new photo is the one to remove') from v1, v2;
select is((pg_temp.mine() ->> 'total')::int, n - 1, 'and the entry leaves the log at once') from total_before;
select is(pg_temp.left(v1.id), array[v2.id::text], 'the deletion is not over while that photo is stored') from v1, v2;
select is((select count(*)::int from public.entry_leftovers(:'b', id)), 0, 'which nobody else can ask about') from v1;
select pg_temp.remove(id) from v2;
select public.settle_trays();
select is(pg_temp.left(id), '{}', 'then it is') from v1;
select is(public.begin_tray_deletion(:'a', id), null, 'doing it again is harmless') from v1;

-- Retaken twice, with the photo in the middle not yet removed
create temp table w1 as select pg_temp.blocked(42) as id;
create temp table w2 as select pg_temp.save(43, id) as id from w1;
select pg_temp.check_as(id, 'unsafe', '{face}') from w2;
create temp table w3 as select pg_temp.save(44, id) as id from w2;
select results_eq('select old_id, new_id from private.replaced_trays where new_id = (select id from w3) order by old_id',
  'select x.id, (select id from w3) from (select id from w1 union all select id from w2) x order by x.id', 'every old ID leads to the newest version');
select is(public.begin_tray_deletion(:'a', w1.id), :'a' || '/' || w3.id || '.jpg', 'the first ID deletes the third version') from w1, w3;
select public.settle_trays();
select is(pg_temp.left(w1.id), (select array_agg(i order by i) from unnest(array[w2.id::text, w3.id::text]) i), 'and waits for the photos of both') from w1, w2, w3;
select pg_temp.remove(id) from w3;
select public.settle_trays();
select is(pg_temp.left(w1.id), array[w2.id::text], 'one at a time') from w1, w2;
select is(pg_temp.left(w3.id), array[w2.id::text], 'whichever ID was used') from w3, w2;
select pg_temp.remove(id) from w2;
select public.settle_trays();
select is(pg_temp.left(id), '{}', 'until none is left') from w1;

-- Not while the new photo is being sent
create temp table x1 as select pg_temp.blocked(45) as id;
create temp table x2 as select pg_temp.save(46, id) as id from x1;
select public.claim_check(claim), public.start_send(claim) from public.privacy_checks where tray_id = (select id from x2);
select throws_ok(format('select public.begin_tray_deletion(%L, %L)', :'a', id), '55006', null, 'an old ID waits for the new photo to be out of transit') from x1;

-- Whether trying again could work (finding 5)
create temp table y as select pg_temp.blocked(47) as id;
select ok(public.is_retakeable(:'a', id), 'an entry with a deleted photo can be retaken') from y;
select ok(not public.is_retakeable(:'b', id), 'by its owner only') from y;
select ok(not public.is_retakeable(:'a', id), 'and not once it has been') from w1;

-- Deleted while a retake of it is still being uploaded (Codex review 6, finding 2)
create temp table p1 as select pg_temp.blocked(30) as id;
create temp table half as select (pg_temp.reserve(31, id) ->> 'tray_id')::uuid as id from p1;
create temp table landed as select (pg_temp.reserve(32, id) ->> 'tray_id')::uuid as id from p1;
create temp table elsewhere as select (pg_temp.reserve(33) ->> 'tray_id')::uuid as id;
select pg_temp.put(id) from landed;
select is(public.begin_tray_deletion(:'b', id), null, 'another member deleting it') from p1;
select is((select count(*)::int from public.trays where status = 'uploading' and retake_of = p1.id), 2, 'stops no retake') from p1;
select public.begin_tray_deletion(:'a', id) from p1;
select throws_ok(format('select pg_temp.put(%L)', id), '42501', null, 'a retake can no longer deliver its photo') from half;
select is(pg_temp.finish(id), false, 'and one already stored cannot be saved') from landed;
select public.settle_trays();
select is(pg_temp.left(p1.id), array[landed.id::text], 'the deletion is not over while that photo is stored') from p1, landed;
select is((select status::text from public.trays t where t.id = e.id), 'uploading', 'another tray being saved is left alone') from elsewhere e;
select pg_temp.remove(id) from landed;
select public.settle_trays();
select is(pg_temp.left(id), '{}', 'then it is') from p1;
select is(pg_temp.reserve(31, id) ->> 'status', 'not_retakeable', 'and the retake is told the entry is gone') from p1;

-- The same for a later retake, deleted by the first ID, with the worker of the retake gone for good
create temp table q1 as select pg_temp.blocked(34) as id;
create temp table loser as select (pg_temp.reserve(37, id) ->> 'tray_id')::uuid as id from q1;
create temp table q2 as select pg_temp.save(35, id) as id from q1;
select pg_temp.check_as(id, 'unsafe', '{face}') from q2;
select pg_temp.remove(id) from q2;
select public.settle_trays();
create temp table q3 as select (pg_temp.reserve(36, id) ->> 'tray_id')::uuid as id from q2;
select pg_temp.put(id) from q3;
select pg_temp.put(id) from loser;
select public.begin_tray_deletion(:'a', id) from q1;
select public.settle_trays();
select is(pg_temp.left(q1.id), (select array_agg(i order by i) from unnest(array[q3.id::text, loser.id::text]) i), 'every unfinished retake of any version is waited for') from q1, q3, loser;
select is((select count(*)::int from public.photos_to_purge(100) f where f like '%' || q3.id || '%' or f like '%' || loser.id || '%'), 2, 'and the sweep may remove their photos at once') from q3, loser;
select ok(not has_function_privilege('authenticated', 'private.entry_versions(uuid, uuid)', 'execute'), 'members cannot ask which versions an entry had');
select * from finish();
rollback;
