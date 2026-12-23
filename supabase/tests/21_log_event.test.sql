-- The log event: one for each saved tray, queued with the save, and never tied to a deleted tray.
begin;
select plan(17);
delete from auth.users;
set local storage.allow_delete_query = 'true';
delete from storage.objects where bucket_id = 'tray-photos';
insert into auth.users (id, email, email_confirmed_at, aud, role) values
  ('00000000-0000-0000-0000-0000000000a1', 'owner@example.test', now(), 'authenticated', 'authenticated');
insert into public.profiles (id, display_name, friend_code) values ('00000000-0000-0000-0000-0000000000a1', 'Alex', 'AAAA2222');
\set a '00000000-0000-0000-0000-0000000000a1'
create function pg_temp.reserve() returns jsonb language sql as $$
  select public.reserve_tray('00000000-0000-0000-0000-0000000000a1', '20000000-0000-0000-0000-000000000001', 'exam', current_date) $$;
create temp view logs as select * from public.analytics_delivery where event = 'log';

select ok(public.is_known_client('1.0.0', 'ios') and public.is_known_client('1.0.0', 'android'), 'shipped builds are known');
select ok(not public.is_known_client('9.9.9', 'ios') and not public.is_known_client('1.0.0', 'web')
  and not public.is_known_client(null, 'ios') and not public.is_known_client('1.0.0', null), 'anything else is not');

create temp table t as select (pg_temp.reserve() ->> 'tray_id')::uuid as id;
select is((select public.finish_tray(:'a', id, '1.0.0', 'ios') from t), false, 'without a stored photo nothing is saved');
select is((select count(*)::int from logs), 0, 'and no event is queued');
insert into storage.objects (bucket_id, name) select 'tray-photos', :'a' || '/' || id || '.jpg' from t;
select throws_ok(format('select public.finish_tray(%L, %L, %L, %L)', :'a', id, '9.9.9', 'ios'), '22P02', null, 'an unknown build cannot save') from t;
select is((select count(*)::int from logs), 0, 'and leaves no event');
select is((select public.finish_tray(:'a', id, '1.0.0', 'ios') from t), true, 'the save works');
select results_eq('select actor_id, tray_id, intent::text, app_version::text, platform::text, delivered_at from logs',
  $$select '00000000-0000-0000-0000-0000000000a1'::uuid, id, 'private', '1.0.0', 'ios', null::timestamptz from t$$, 'and queues one log event');
select ok((select log_id is not null and log_id <> tray_id and log_id <> event_id and event_id <> tray_id from logs), 'its correlation ID is unrelated to the tray');
select is((select occurred_at from logs), (select saved_at from public.trays), 'it happened when the tray was saved');
select is(pg_temp.reserve() ->> 'status', 'saved', 'the same save again');
select is((select public.finish_tray(:'a', id, '1.0.0', 'ios') from t), false, 'changes nothing');
select is((select count(*)::int from logs), 1, 'and adds no second event');
select throws_ok($$insert into public.analytics_delivery (actor_id, event, app_version, platform) values ('00000000-0000-0000-0000-0000000000a1', 'log', '1.0.0', 'ios')$$, '23514', null, 'a log event needs its own fields');
select throws_ok($$insert into public.analytics_delivery (actor_id, event, app_version, platform) values ('00000000-0000-0000-0000-0000000000a1', 'wave', '1.0.0', 'ios')$$, '23514', null, 'later events are still refused');

select public.begin_tray_deletion(:'a', id) from t;
delete from storage.objects where bucket_id = 'tray-photos';
select public.settle_trays();
select is((select count(*)::int from logs where tray_id is null and log_id is not null), 1, 'deleting the tray keeps the event and unlinks it');
select public.begin_account_deletion(:'a');
select is((select count(*)::int from logs), 0, 'deleting the account cancels it');
select * from finish();
rollback;
