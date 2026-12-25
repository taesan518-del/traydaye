-- Finding members, friend requests, blocking, reporting and the welcome offer.
begin;
select plan(158);
delete from auth.users;
-- Reports in the local database were just counted by that.
delete from public.report_reasons;
\set a '00000000-0000-0000-0000-0000000000a1'
\set b '00000000-0000-0000-0000-0000000000b2'
\set c '00000000-0000-0000-0000-0000000000c3'
\set d '00000000-0000-0000-0000-0000000000d4'
\set e '00000000-0000-0000-0000-0000000000e5'
\set s '00000000-0000-0000-0000-0000000000f6'
insert into auth.users (id, email, email_confirmed_at, aud, role)
select x::uuid, right(x, 2) || '@friends.example.test', now(), 'authenticated', 'authenticated'
from unnest(array[:'a', :'b', :'c', :'d', :'e', :'s']) x;
insert into public.profiles (id, first_name, last_name, username) values
  (:'a', 'Alex', 'Ng', 'alexng'), (:'b', 'Mina', 'Van Dyk', 'toothfairy'), (:'c', 'Omar', 'Minter', 'omar_m'),
  (:'d', 'Dana', 'Lee', 'dana'), (:'s', 'San', 'Tae', 'san');
insert into public.profiles (id, first_name) values (:'e', 'Mindy'); -- joined with an invite, not finished
insert into public.trays (id, owner_id, procedure_category, tray_date, save_key, status, saved_at, check_cutoff_at)
values ('10000000-0000-0000-0000-0000000000b2', :'b', 'exam', current_date, gen_random_uuid(), 'private', now(), now() + interval '24 hours');

-- Runs a call as one member, or signed out.
create function pg_temp.go(p_user uuid, p_sql text) returns text language plpgsql as $$
declare v text;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_user, 'role', 'authenticated')::text, true);
  set local role authenticated;
  execute 'select (' || p_sql || ')::text' into v;
  reset role;
  return v;
end; $$;
create function pg_temp.find(p_user uuid, p_query text) returns text language sql as $$
  select coalesce(string_agg(x ->> 'username', ',' order by x ->> 'username'), '')
  from jsonb_array_elements(pg_temp.go(p_user, format('public.search_members(%L)', p_query))::jsonb -> 'people') x $$;
create function pg_temp.on(p_user uuid, p_name text, p_other uuid, p_more text default '') returns text language sql as $$
  select pg_temp.go(p_user, format('public.%I(%L%s)', p_name, p_other, p_more)) $$;
create function pg_temp.lists(p_user uuid) returns text language sql as $$
  select (select string_agg(k || ':' || (select coalesce(string_agg(x ->> 'username', ','), '') from jsonb_array_elements(j -> k) x), ' ' order by k)
    from unnest(array['friends', 'received', 'sent']) k)
  from (select pg_temp.go(p_user, 'public.my_connections()')::jsonb as j) q $$;

-- Nobody reads or writes the tables -------------------------------------------------------------
select ok((select bool_and(relrowsecurity) from pg_class where oid in ('public.friendships'::regclass, 'public.blocks'::regclass, 'public.reports'::regclass,
  'public.report_reasons'::regclass, 'private.member_limits'::regclass, 'private.welcome_friend'::regclass)), 'RLS is on for every new table');
select is((select count(*)::int from unnest(array['anon', 'authenticated']) r,
    unnest(array['public.friendships', 'public.blocks', 'public.reports', 'public.report_reasons', 'private.member_limits', 'private.welcome_friend', 'private.reports_to_read']) t,
    unnest(array['SELECT', 'INSERT', 'UPDATE', 'DELETE']) p where has_table_privilege(r, t, p)), 0, 'no client can read or change any of them directly');
select is((select count(*)::int from pg_proc p where p.pronamespace = 'private'::regnamespace
    and p.proname in ('people', 'card', 'hold_pair', 'within_limit', 'is_member', 'is_blocked', 'set_welcome_friend', 'tally_reports', 'close_welcome')
    and (has_function_privilege('anon', p.oid, 'EXECUTE') or has_function_privilege('authenticated', p.oid, 'EXECUTE'))), 0, 'or call the private helpers');
set local role anon;
select throws_ok('select public.' || x, '42501', null, 'signed out: ' || x) from unnest(array[
  'search_members(''mina'')', 'member_card(null)', 'my_connections()', 'send_friend_request(null)', 'answer_friend_request(null, true)', 'cancel_friend_request(null)',
  'remove_friend(null)', 'welcome_offer()', 'answer_welcome(null, true)', 'block_member(null)', 'unblock_member(null)', 'my_blocks()', 'report_member(null, ''other'')']) x;
reset role;
set local role authenticated;
set local request.jwt.claims to '{"sub":"00000000-0000-0000-0000-0000000000a1","role":"authenticated"}';
select throws_ok('select * from public.' || t, '42501', null, 'a member cannot read ' || t) from unnest(array['friendships', 'blocks', 'reports', 'report_reasons']) t;
select throws_ok($$insert into public.friendships (requester_id, addressee_id, status, responded_at) values
  ('00000000-0000-0000-0000-0000000000b2', '00000000-0000-0000-0000-0000000000a1', 'accepted', now())$$, '42501', null, 'or make a friendship');
select throws_ok($$insert into public.reports (reporter_id, reported_user_id, reason) values
  ('00000000-0000-0000-0000-0000000000b2', '00000000-0000-0000-0000-0000000000c3', 'other')$$, '42501', null, 'or a report in someone else''s name');
reset role;

-- Search ------------------------------------------------------------------------------------------
select is(pg_temp.find(:'a', x.q), x.found, x.why) from (values
  ('min', 'omar_m,toothfairy', 'the start of a first name or a last name'),
  ('MINA', 'toothfairy', 'in any case'),
  ('  mina   van ', 'toothfairy', 'the start of a full name, with untidy spaces'),
  ('van d', 'toothfairy', 'a last name of two words'),
  ('tooth', 'toothfairy', 'the start of a username'),
  ('@tooth', 'toothfairy', 'with an @'),
  ('inter', '', 'not the middle of a name'),
  ('fairy', '', 'or of a username'),
  ('mina dyk', '', 'or a full name with a piece missing'),
  ('o%', '', 'a percent sign is only a percent sign'),
  ('omar_', 'omar_m', 'and an underscore only an underscore'),
  ('omar-', '', 'which matches nothing else'),
  ('alex', '', 'nobody finds themselves'),
  ('mindy', '', 'or someone who has not finished joining'),
  ('nobody', '', 'or someone who is not there')) as x (q, found, why);
select is(pg_temp.go(:'a', 'public.search_members('' m '')')::jsonb ->> 'status', 'too_short', 'one letter is too short');
select is(pg_temp.go(:'a', 'public.search_members(null)')::jsonb ->> 'status', 'too_short', 'and so is nothing');
select is(pg_temp.go(:'a', 'public.search_members(''tooth'')')::jsonb -> 'people',
  jsonb_build_array(jsonb_build_object('id', :'b', 'first_name', 'Mina', 'last_name', 'Van Dyk', 'username', 'toothfairy', 'relation', 'none')), 'a result holds only this');
select is(pg_temp.go(:'e', 'public.search_members(''mina'')')::jsonb, '{"status": "not_member"}', 'someone who has not finished joining cannot search');
select is(pg_temp.lists(:'e'), 'friends: received: sent:', 'and has no lists');
select is(pg_temp.on(:'e', 'send_friend_request', :'b'), 'not_found', 'or requests');

-- Requests ----------------------------------------------------------------------------------------
select is(pg_temp.on(:'a', 'send_friend_request', :'b'), 'sent', 'Alex asks Mina');
select is(pg_temp.on(:'a', 'send_friend_request', :'b'), 'sent', 'asking twice is one request');
select is((select count(*)::int from public.friendships), 1, 'one row');
select is(pg_temp.lists(:'a'), 'friends: received: sent:toothfairy', 'Alex sees it as sent');
select is(pg_temp.lists(:'b'), 'friends: received:alexng sent:', 'Mina as received');
select is(pg_temp.lists(:'c'), 'friends: received: sent:', 'and Omar not at all');
select is(pg_temp.on(:'a', 'answer_friend_request', :'b', ', true'), 'not_found', 'Alex cannot accept it for Mina');
select is(pg_temp.on(:'c', 'answer_friend_request', :'a', ', true'), 'not_found', 'nor can Omar');
select is(pg_temp.on(:'b', 'cancel_friend_request', :'a'), 'none', 'and Mina cannot withdraw it');
select is(pg_temp.on(:'a', 'remove_friend', :'b'), 'none', 'removing a friend leaves a request alone');
select is((select status::text from public.friendships), 'pending', 'it still waits');
select is(pg_temp.on(:'b', 'send_friend_request', :'a'), 'received', 'asking back does not accept it either');
select is(pg_temp.on(:'b', 'answer_friend_request', :'a', ', null'), 'not_found', 'no answer is not an answer');
select is(pg_temp.on(:'b', 'answer_friend_request', :'a', ', true'), 'friends', 'Mina accepts');
select is(pg_temp.on(:'b', 'answer_friend_request', :'a', ', false'), 'friends', 'a late no does not undo it');
select is(pg_temp.lists(:'a') || ' / ' || pg_temp.lists(:'b'), 'friends:toothfairy received: sent: / friends:alexng received: sent:', 'both list each other');
select is(pg_temp.on(:'a', 'cancel_friend_request', :'b'), 'friends', 'a late withdrawal leaves the friendship');
select is(pg_temp.go(:'a', format('public.member_card(%L)', :'b'))::jsonb ->> 'relation', 'friends', 'and one person says the same');
select is(pg_temp.go(:'a', $$(select count(*) from public.trays)$$), '0', 'friends cannot read each other''s trays');
select is(pg_temp.go(:'a', $$(select count(*) from public.profiles)$$), '1', 'or each other''s profile rows');
select is(pg_temp.on(:'b', 'remove_friend', :'a'), 'none', 'either one can end it');
select is(pg_temp.lists(:'a'), 'friends: received: sent:', 'and it is gone for both');
select is(pg_temp.on(:'a', 'send_friend_request', :'c'), 'sent', 'Alex asks Omar');
select is(pg_temp.on(:'a', 'cancel_friend_request', :'c'), 'none', 'and withdraws');
select is(pg_temp.on(:'c', 'answer_friend_request', :'a', ', true'), 'not_found', 'too late to accept');
select is(pg_temp.on(:'a', 'send_friend_request', :'c'), 'sent', 'Alex asks again');
select is(pg_temp.on(:'c', 'answer_friend_request', :'a', ', false'), 'declined', 'Omar declines');
select is(pg_temp.lists(:'a') || pg_temp.go(:'a', format('public.member_card(%L)', :'c')), 'friends: received: sent:' ||
  jsonb_build_object('id', :'c', 'first_name', 'Omar', 'last_name', 'Minter', 'username', 'omar_m', 'relation', 'none')::text, 'which is not announced');
select is(pg_temp.on(:'a', 'send_friend_request', x.id::uuid), 'not_found', x.why) from (values
  (:'a', 'nobody can ask themselves'), ('00000000-0000-0000-0000-00000000dead', 'or someone who is not there'),
  (:'e', 'or someone who has not finished joining'), (null, 'or nobody')) as x (id, why);
select throws_ok(format('insert into public.friendships (requester_id, addressee_id) values (%L, %L), (%L, %L)', :'a', :'d', :'d', :'a'), '23505', null, 'two people have at most one row');

-- Blocks ------------------------------------------------------------------------------------------
select pg_temp.on(:'a', 'send_friend_request', :'b'), pg_temp.on(:'b', 'answer_friend_request', :'a', ', true');
select pg_temp.on(:'a', 'send_friend_request', :'c'), pg_temp.on(:'d', 'send_friend_request', :'a');
select is(pg_temp.on(:'a', 'block_member', x.id::uuid), 'blocked', x.why) from (values
  (:'b', 'Alex blocks a friend'), (:'c', 'someone they asked'), (:'d', 'someone who asked them'), (:'d', 'and the same person twice')) as x (id, why);
select is((select count(*)::int from public.friendships), 0, 'which ends the friendship and both requests');
select is((select count(*)::int from public.blocks), 3, 'one block each');
select is(pg_temp.find(:'a', 'mina') || pg_temp.find(:'b', 'alex'), '', 'neither can find the other');
select is(pg_temp.go(:'b', 'public.search_members(''alex'')'), pg_temp.go(:'b', 'public.search_members(''nobody'')'), 'and the answer is the same as for nobody');
select is(pg_temp.go(:'b', format('public.member_card(%L)', :'a')), null, 'nor open the other');
select is(pg_temp.on(:'b', 'send_friend_request', :'a') || pg_temp.on(:'a', 'send_friend_request', :'b'), 'not_foundnot_found', 'or ask');
select is(pg_temp.on(:'b', 'report_member', :'a', ', ''other'''), 'not_found', 'the blocked person cannot report who they cannot see');
select is(pg_temp.on(:'a', 'report_member', :'b', ', ''harassment'''), 'reported', 'the one who blocked still can');
select is(jsonb_array_length(pg_temp.go(:'a', 'public.my_blocks()')::jsonb), 3, 'Alex sees who they blocked');
select is(pg_temp.go(:'b', 'public.my_blocks()'), '[]', 'Mina is not told');
select is(pg_temp.on(:'b', 'unblock_member', :'a'), 'unblocked', 'Mina unblocking');
select is(pg_temp.find(:'b', 'alex'), '', 'does not lift Alex''s block');
select is(pg_temp.on(:'b', x, :'a', m), pg_temp.on(:'b', x, '00000000-0000-0000-0000-00000000dead', m), 'the same answer as for nobody: ' || x)
from (values ('block_member', ''), ('unblock_member', ''), ('report_member', ', ''other'''), ('send_friend_request', ''), ('answer_friend_request', ', true'), ('cancel_friend_request', ''), ('remove_friend', '')) as v (x, m);
select is(pg_temp.go(:'b', 'public.my_blocks()'), '[]', 'and trying to block Alex does not bring back their name');
select is(pg_temp.on(:'a', 'unblock_member', :'b'), 'unblocked', 'Alex unblocks');
select is(pg_temp.find(:'a', 'mina') || pg_temp.find(:'b', 'alex'), 'toothfairyalexng', 'with both gone they can find each other');
select is(pg_temp.lists(:'a'), 'friends: received: sent:', 'and are still not friends');
select is(pg_temp.on(:'a', 'block_member', :'a'), 'not_found', 'nobody can block themselves');

-- Reports -----------------------------------------------------------------------------------------
select is(pg_temp.on(:'b', 'report_member', :'c', format(', %L', r)), 'reported', 'a report: ' || r) from unnest(enum_range(null::public.report_reason)) r;
select is(pg_temp.on(:'b', 'report_member', :'c', ', ''other'''), 'reported', 'the same again');
select is((select count(*)::int from public.reports where reporter_id = :'b' and reported_user_id = :'c'), 4, 'is one report');
select is(pg_temp.on(:'b', 'report_member', x.id::uuid, format(', %L', x.reason)), x.status, x.why) from (values
  (:'c', 'he was rude', 'invalid_reason', 'no free text'), (:'c', null, 'invalid_reason', 'a reason is needed'),
  (:'b', 'other', 'not_found', 'nobody reports themselves'), (:'e', 'other', 'not_found', 'or someone unseen')) as x (id, reason, status, why);
select is((select reported_member || ' by ' || reported_by from private.reports_to_read where reason = 'patient_info'), 'Omar Minter (@omar_m) by Mina Van Dyk (@toothfairy)',
  'San reads who and by whom');
select lives_ok($$update public.reports set status = 'dismissed' where reason = 'other'$$, 'and answers it');
select is(pg_temp.on(:'b', 'report_member', :'c', ', ''other'''), 'reported', 'after which it can be reported again');

-- Welcome offer -----------------------------------------------------------------------------------
select is(pg_temp.go(:'a', 'public.welcome_offer()'), null, 'no offer until San''s account is set');
select is(pg_temp.go(:'a', format('public.answer_welcome(%L, true)', :'s')), 'not_found', 'and nothing to answer');
select throws_ok($$select private.set_welcome_friend('nobody')$$, 'P0001', null, 'a wrong username is noticed');
select matches(private.set_welcome_friend(' SAN '), '@san ', 'San''s account is set by username');
select is(pg_temp.go(:'a', 'public.welcome_offer()')::jsonb, jsonb_build_object('id', :'s', 'first_name', 'San', 'last_name', 'Tae', 'username', 'san', 'relation', 'none'), 'San is offered');
select is(pg_temp.go(:'s', 'public.welcome_offer()'), null, 'but not to San');
select is(pg_temp.go(:'e', 'public.welcome_offer()'), null, 'or someone who has not finished joining');
select is((select count(*)::int from public.friendships), 0, 'nobody is a friend without answering');
select is(pg_temp.go(:'a', format('public.answer_welcome(%L, true)', :'s')), 'friends', 'yes');
select is(pg_temp.lists(:'s'), 'friends:alexng received: sent:', 'makes the two friends');
select is((select requester_id from public.friendships), :'a'::uuid, 'with the new member as requester');
select is(pg_temp.on(:'a', 'remove_friend', :'s') || pg_temp.go(:'a', format('public.answer_welcome(%L, true)', :'s')), 'noneanswered', 'a second answer does nothing');
select is(pg_temp.go(:'a', 'public.welcome_offer()') || pg_temp.lists(:'a'), null, 'and there is no second offer');
select is(pg_temp.go(:'b', format('public.answer_welcome(%L, false)', :'s')), 'declined', 'no');
select is(pg_temp.go(:'b', 'public.welcome_offer()') is null and pg_temp.lists(:'b') = 'friends: received: sent:', true, 'is remembered and makes nothing');
select pg_temp.on(:'s', 'send_friend_request', :'d');
select is(pg_temp.go(:'d', format('public.answer_welcome(%L, true)', :'s')), 'friends', 'yes to San');
select is((select status::text from public.friendships), 'accepted', 'also answers a request San has sent');
select pg_temp.on(:'c', 'block_member', :'s');
select is(pg_temp.go(:'c', 'public.welcome_offer()'), null, 'no offer across a block');
select is(pg_temp.go(:'c', format('public.answer_welcome(%L, true)', :'s')), 'not_found', 'and no answer');
select isnt((select welcome_answered_at from public.profiles where id = :'c'), null, 'the offer is closed');
select pg_temp.on(:'c', 'unblock_member', :'s');
select is(pg_temp.go(:'c', 'public.welcome_offer()'), null, 'and stays closed after unblocking');
update public.profiles set welcome_answered_at = null where id = :'c';
select is(pg_temp.go(:'c', format('public.answer_welcome(%L, true)', :'a')), 'not_found', 'a yes to somebody who is not the one on offer does nothing');
select is((select welcome_answered_at from public.profiles where id = :'c'), null, 'and leaves the offer open');
select pg_temp.on(:'s', 'send_friend_request', :'c');
select pg_temp.on(:'c', 'answer_friend_request', :'s', ', true');
select pg_temp.on(:'s', 'remove_friend', :'c');
select is(pg_temp.go(:'c', 'public.welcome_offer()'), null, 'no offer after a friendship with San has ended');

-- Limits ------------------------------------------------------------------------------------------
update private.member_limits set used = 60, window_start = clock_timestamp() where user_id = :'b' and action = 'search';
select is(pg_temp.go(:'b', 'public.search_members(''omar'')')::jsonb, '{"status": "rate_limited"}', 'the 61st search in a minute is refused');
update private.member_limits set window_start = clock_timestamp() - interval '61 seconds' where user_id = :'b' and action = 'search';
select is(pg_temp.find(:'b', 'omar'), 'omar_m', 'and allowed a minute later');
insert into private.member_limits values (:'b', 'request', clock_timestamp(), 30), (:'d', 'report', clock_timestamp(), 20);
select is(pg_temp.on(:'b', 'send_friend_request', :'c'), 'rate_limited', 'so is the 31st request in an hour');
select is(pg_temp.on(:'d', 'report_member', :'c', ', ''other'''), 'rate_limited', 'and the 21st report');
select is((select count(*)::int from information_schema.columns where table_schema = 'private' and table_name = 'member_limits'
  and column_name not in ('user_id', 'action', 'window_start', 'used')), 0, 'what was searched for is not kept');

-- Deleting an account -----------------------------------------------------------------------------
delete from private.member_limits;
select pg_temp.on(:'b', 'send_friend_request', :'c'), pg_temp.on(:'c', 'send_friend_request', :'d');
select pg_temp.on(:'c', 'report_member', :'d', ', ''other''');
select pg_temp.on(:'a', 'unblock_member', :'c');
select pg_temp.on(:'c', 'block_member', :'a');
select public.begin_account_deletion(:'c');
select is(pg_temp.on(:'c', 'unblock_member', :'a'), 'unblocked', 'an account being deleted is told nothing special');
select is((select count(*)::int from public.blocks where blocker_id = :'c' and blocked_id = :'a'), 1, 'and cannot unblock');
select is(pg_temp.find(:'b', 'omar'), '', 'an account being deleted cannot be found');
select is(pg_temp.lists(:'b'), 'friends: received: sent:', 'and is in no list');
select is(pg_temp.on(:'b', x, :'c'), 'not_found', 'or by ' || x) from unnest(array['send_friend_request', 'block_member']) x;
select is(pg_temp.go(:'c', 'public.search_members(''mina'')')::jsonb ->> 'status', 'not_member', 'and cannot search');
create temp table expected as select reason, count(*)::int as total from public.reports where reported_user_id = :'c' group by reason;
delete from auth.users where id = :'c';
select is((select count(*)::int from public.friendships where :'c' in (requester_id, addressee_id))
  + (select count(*)::int from public.blocks where :'c' in (blocker_id, blocked_id))
  + (select count(*)::int from public.reports where :'c' in (reporter_id, reported_user_id))
  + (select count(*)::int from private.member_limits where user_id = :'c'), 0, 'deleting removes friendships, requests, blocks and reports');
select results_eq('select reason, total from public.report_reasons order by reason', 'select reason, total from expected order by reason', 'only a count by reason stays');
select is((select count(*)::int from public.friendships), 1, 'other people''s friendships stay');
delete from auth.users where id = :'s';
select is(pg_temp.go(:'a', 'public.my_connections()')::jsonb ->> 'friends', '[]', 'San''s account can go too');
select is((select count(*)::int from private.welcome_friend), 0, 'and is then no longer offered');
select * from finish();
rollback;
