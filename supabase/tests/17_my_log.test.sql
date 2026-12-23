-- Totals, weeks across New Year, calendar days and yearly categories.
begin;
select plan(25);
delete from auth.users;
insert into auth.users (id, email, email_confirmed_at, aud, role) values
  ('00000000-0000-0000-0000-0000000000a1', 'owner@example.test', now(), 'authenticated', 'authenticated');
insert into public.profiles (id, display_name, friend_code) values ('00000000-0000-0000-0000-0000000000a1', 'Alex', 'AAAA2222');

create temp sequence n;
create function pg_temp.log(p_date date, p_category text default 'exam') returns uuid language sql as $$
  insert into public.trays (owner_id, save_key, procedure_category, tray_date, status, saved_at, check_cutoff_at)
  select '00000000-0000-0000-0000-0000000000a1', gen_random_uuid(), p_category::public.tray_category, p_date, 'checking', s, s + interval '24 hours'
  from (select now() + nextval('n') * interval '1 second' as s) x
  returning id $$;
create function pg_temp.mine(p_month date) returns jsonb language plpgsql as $$
declare r jsonb; begin
  set local role authenticated;
  set local request.jwt.claims to '{"sub":"00000000-0000-0000-0000-0000000000a1","role":"authenticated"}';
  r := public.my_log(p_month); reset role; return r; end $$;

select is(pg_temp.mine('2026-12-01'), '{"total":0,"weeks":0,"days":[],"categories":[],"recent":[]}'::jsonb, 'an empty log');

-- Monday 28 December 2026 to Sunday 3 January 2027 is one week.
select pg_temp.log('2026-12-28');
select is(pg_temp.mine('2026-12-01') ->> 'weeks', '1', 'the first tray makes one week');
select pg_temp.log('2026-12-31');
select pg_temp.log('2027-01-01', 'filling');
select pg_temp.log('2027-01-03', 'filling');
select is(pg_temp.mine('2027-01-01') ->> 'weeks', '1', 'the week across New Year counts once');
select pg_temp.log('2027-01-04');
select is(pg_temp.mine('2027-01-01') ->> 'weeks', '2', 'Monday starts a new week');
select pg_temp.log('2026-12-27');
select is(pg_temp.mine('2027-01-01') ->> 'weeks', '3', 'Sunday belongs to the week before');
select pg_temp.log('2025-12-29');
select is(pg_temp.mine('2027-01-01') ->> 'weeks', '4', 'the same week a year earlier counts separately, and weeks never reset');
select pg_temp.log('2024-12-30');
select pg_temp.log('2025-01-05');
select is(pg_temp.mine('2027-01-01') ->> 'weeks', '5', 'and so for any New Year');

set local timezone to 'Pacific/Kiritimati';
select is(pg_temp.mine('2027-01-01') ->> 'weeks', '5', 'the same in a time zone 14 hours ahead');
select is(jsonb_array_length(pg_temp.mine('2027-01-01') -> 'days'), 3, 'with the same calendar days');
set local timezone to 'Pacific/Pago_Pago';
select is(pg_temp.mine('2027-01-01') ->> 'weeks', '5', 'and 11 hours behind');
select is(jsonb_array_length(pg_temp.mine('2027-01-01') -> 'days'), 3, 'with the same calendar days');
reset timezone;

select is(pg_temp.mine('2027-01-01') ->> 'total', '9', 'total counts every tray');
select is(pg_temp.mine('2027-01-01') -> 'categories', '[{"category":"filling","count":2},{"category":"exam","count":1}]'::jsonb, 'categories count the year shown, most first');
select is(pg_temp.mine('2026-02-01') -> 'categories', '[{"category":"exam","count":3}]'::jsonb, 'whichever month of it is open');

create temp table latest as select pg_temp.log('2027-01-04', 'endo') as id;
select is(pg_temp.mine('2027-01-15') -> 'days' -> 2, (select jsonb_build_object('date', '2027-01-04', 'count', 2, 'latest', id) from latest), 'a day shows how many trays and the latest one');
select is(pg_temp.mine('2027-01-01') -> 'recent', '["endo","exam","filling"]'::jsonb, 'recent categories, last used first');
select pg_temp.log('2027-01-05', 'kids');
select is(pg_temp.mine('2027-01-01') -> 'recent', '["kids","endo","exam"]'::jsonb, 'three at most');

update public.trays set status = 'deleting' where tray_date = '2027-01-05';
select is(pg_temp.mine('2027-01-01') ->> 'total', '10', 'a tray being deleted stops counting at once');
update public.trays set status = 'check_failed', photo_purged_at = now(), purge_reason = 'check_expired' where id = (select id from latest);
select is(pg_temp.mine('2027-01-01') ->> 'total', '10', 'an entry whose photo was purged still counts');

-- The calendar shows the latest photo that is still there, and counts every tray.
create function pg_temp.day() returns jsonb language sql as $$ select pg_temp.mine('2027-02-01') -> 'days' -> 0 $$;
create temp table three as select pg_temp.log('2027-02-01') as first;
alter table three add second uuid, add third uuid;
update three set second = pg_temp.log('2027-02-01');
update three set third = pg_temp.log('2027-02-01');
update public.trays set status = 'private' where id = (select first from three);
update public.trays set status = 'blocked', photo_purged_at = now(), purge_reason = 'unsafe' where id = (select third from three);
select is(pg_temp.day() ->> 'latest', (select second::text from three), 'when the latest photo was deleted, the day shows the one before it');
update public.trays set check_cutoff_at = now() + interval '119 seconds' where id = (select second from three);
select is(pg_temp.day() ->> 'latest', (select first::text from three), 'nor one that is too near its 24 hours to get a link');
update public.trays set status = 'check_failed', saved_at = now() - interval '25 hours', check_cutoff_at = now() - interval '1 hour' where id = (select second from three);
select is(pg_temp.day() ->> 'latest', (select first::text from three), 'or that is past them');
select is(pg_temp.day() ->> 'count', '3', 'the number still counts every tray');
update public.trays set status = 'blocked' where id = (select first from three);
select is(pg_temp.day() ->> 'latest', (select third::text from three), 'with none left it is a tray without a photo, so the square is grey');
select is(pg_temp.day() ->> 'count', '3', 'and still counts all three');
select * from finish();
rollback;
