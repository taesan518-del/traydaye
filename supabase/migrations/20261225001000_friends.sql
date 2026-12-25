-- Slice 04: finding members, friend requests, San's welcome offer, blocking and reporting people
-- (docs/data-model.md, "Friends slice"; docs/privacy-rules.md, "Who can see what" and "Reporting").
--
-- Clients have no direct access to any of these tables. Every read and write goes through the
-- functions below, which take the caller from auth.uid() and answer "not_found" in the same way for
-- someone who doesn't exist, is being deleted, or has blocked the caller.
--
-- Locking: both Auth users FOR KEY SHARE, lowest ID first, then a lock on the unordered pair. An
-- account deletion takes its user FOR UPDATE, so it either waits for a step on the pair and removes
-- what it did, or makes the step wait and then find the account gone.

-- The unused friend codes go. join_traydaye is as before without them.
alter table public.profiles drop column friend_code;
alter table public.profiles add column welcome_answered_at timestamptz;
drop function private.random_code(integer);

create or replace function public.join_traydaye(
  p_user_id uuid,
  p_first_name text,
  p_last_name text,
  p_username text,
  p_app_version text,
  p_platform text
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_first text := private.clean_name(p_first_name);
  v_last text := private.clean_name(p_last_name);
  v_username text := lower(btrim(p_username));
  v_name_pattern constant text := '^[[:alpha:]][[:alpha:] ''-]{0,29}$';
  v_profile public.profiles%rowtype;
begin
  if p_user_id is null then
    return jsonb_build_object('status', 'email_unverified');
  end if;

  perform private.lock_accounts();
  perform private.hold_user(p_user_id);

  if private.is_deleting(p_user_id) then
    return jsonb_build_object('status', 'account_deleting');
  end if;
  if not exists (
    select 1 from auth.users u where u.id = p_user_id and u.email_confirmed_at is not null
  ) then
    return jsonb_build_object('status', 'email_unverified');
  end if;

  select * into v_profile from public.profiles p where p.id = p_user_id;
  if found and v_profile.username is not null then
    return jsonb_build_object('status', 'already_member');
  end if;

  if not public.is_known_client(p_app_version, p_platform) then
    return jsonb_build_object('status', 'invalid_client');
  end if;
  -- Someone who joined with an invite keeps the first name they have, whatever was sent.
  if v_profile.id is null and not coalesce(v_first ~ v_name_pattern, false)
     or not coalesce(v_last ~ v_name_pattern, false) then
    return jsonb_build_object('status', 'invalid_name');
  end if;
  if not coalesce(v_username ~ '^[a-z0-9_]{3,20}$', false) then
    return jsonb_build_object('status', 'invalid_username');
  end if;

  if v_profile.id is not null then
    begin
      update public.profiles set last_name = v_last, username = v_username
      where id = p_user_id;
    exception when unique_violation then
      return jsonb_build_object('status', 'username_taken');
    end;
    return jsonb_build_object('status', 'joined');
  end if;

  begin
    insert into public.profiles (id, first_name, last_name, username) values (p_user_id, v_first, v_last, v_username);
  exception when unique_violation then
    -- The caller has no profile and is held, so only the username can clash.
    return jsonb_build_object('status', 'username_taken');
  end;

  insert into public.analytics_delivery (actor_id, event, app_version, platform)
  values (p_user_id, 'sign_up', p_app_version::public.app_build, p_platform::public.client_platform);

  return jsonb_build_object('status', 'joined');
end;
$$;

-- Tables ------------------------------------------------------------------------------------------

create type public.friendship_status as enum ('pending', 'accepted');
create table public.friendships (
  requester_id uuid not null references auth.users (id) on delete cascade,
  addressee_id uuid not null references auth.users (id) on delete cascade,
  status public.friendship_status not null default 'pending',
  created_at timestamptz not null default now(),
  responded_at timestamptz,
  primary key (requester_id, addressee_id),
  constraint friendships_two_people check (requester_id <> addressee_id),
  constraint friendships_answered check ((status = 'accepted') = (responded_at is not null))
);
-- One row for two people, whoever asked.
create unique index friendships_pair on public.friendships (least(requester_id, addressee_id), greatest(requester_id, addressee_id));
create index friendships_addressee on public.friendships (addressee_id);

create table public.blocks (
  blocker_id uuid not null references auth.users (id) on delete cascade,
  blocked_id uuid not null references auth.users (id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (blocker_id, blocked_id),
  constraint blocks_two_people check (blocker_id <> blocked_id)
);
create index blocks_blocked on public.blocks (blocked_id);

-- San reads and answers these in the dashboard: see private.reports_to_read.
create type public.report_reason as enum ('patient_info', 'inappropriate', 'harassment', 'other');
create type public.report_status as enum ('open', 'actioned', 'dismissed');
create table public.reports (
  id uuid primary key default gen_random_uuid(),
  -- The profile rather than the Auth user, so the tally below is taken before these rows go.
  reporter_id uuid not null references public.profiles (id) on delete cascade,
  reported_user_id uuid not null references public.profiles (id) on delete cascade,
  reason public.report_reason not null,
  status public.report_status not null default 'open',
  created_at timestamptz not null default now(),
  constraint reports_two_people check (reporter_id <> reported_user_id)
);
-- Saying the same thing twice before San has answered is one report.
create unique index reports_open on public.reports (reporter_id, reported_user_id, reason) where status = 'open';
create index reports_reported on public.reports (reported_user_id);

create table public.report_reasons (
  reason public.report_reason primary key,
  total integer not null default 0 check (total >= 0)
);

-- Counts each member's recent searches, requests and reports. It never holds what was searched for.
create table private.member_limits (
  user_id uuid not null references auth.users (id) on delete cascade,
  action text not null,
  window_start timestamptz not null,
  used integer not null,
  primary key (user_id, action)
);

-- San's account, for the welcome offer. A server setting: the app never holds it. In the dashboard:
--   select private.set_welcome_friend('sans_username');
create table private.welcome_friend (
  only_row boolean primary key default true check (only_row),
  user_id uuid not null references auth.users (id) on delete cascade
);

alter table public.friendships enable row level security;
alter table public.blocks enable row level security;
alter table public.reports enable row level security;
alter table public.report_reasons enable row level security;
alter table private.member_limits enable row level security;
alter table private.welcome_friend enable row level security;
revoke all on table public.friendships, public.blocks, public.reports, public.report_reasons from public, anon, authenticated;
revoke all on table private.member_limits, private.welcome_friend from public, anon, authenticated;

-- For San ------------------------------------------------------------------------------------------

create function private.set_welcome_friend(p_username text)
returns text
language plpgsql
volatile
set search_path = ''
as $$
declare
  v_id uuid;
begin
  select p.id into v_id from public.profiles p where p.username = lower(btrim(p_username));
  if v_id is null then
    raise exception 'no member has the username %', p_username;
  end if;
  insert into private.welcome_friend (user_id) values (v_id)
  on conflict (only_row) do update set user_id = excluded.user_id;
  return 'New members will be offered @' || lower(btrim(p_username)) || ' as a first friend.';
end;
$$;
revoke all on function private.set_welcome_friend(text) from public;

-- Every report with the names San needs. Answer one with:
--   update public.reports set status = 'actioned' where id = '...';   -- or 'dismissed'
create view private.reports_to_read with (security_invoker = true) as
select r.id, r.created_at, r.status, r.reason,
  a.first_name || ' ' || a.last_name || ' (@' || a.username || ')' as reported_member,
  b.first_name || ' ' || b.last_name || ' (@' || b.username || ')' as reported_by,
  r.reported_user_id, r.reporter_id
from public.reports r
join public.profiles a on a.id = r.reported_user_id
join public.profiles b on b.id = r.reporter_id
order by r.status, r.created_at desc;
revoke all on table private.reports_to_read from public, anon, authenticated;

-- What stays of the reports against a deleted account: how many, by reason (docs/privacy-rules.md,
-- "Deletion"). Runs before the reports go with the profile, in the same transaction.
create function private.tally_reports()
returns trigger
language plpgsql
volatile
security definer
set search_path = ''
as $$
begin
  insert into public.report_reasons (reason, total)
  select r.reason, count(*) from public.reports r where r.reported_user_id = old.id group by r.reason order by r.reason
  on conflict (reason) do update set total = public.report_reasons.total + excluded.total;
  return old;
end;
$$;
revoke all on function private.tally_reports() from public;
create trigger tally_reports before delete on public.profiles
for each row execute function private.tally_reports();

-- Rules shared by the functions below --------------------------------------------------------------

-- Joined, with a name and username, and not being deleted.
create function private.is_member(p_user_id uuid)
returns boolean
language sql
volatile
set search_path = ''
as $$
  select exists (select 1 from public.profiles p where p.id = p_user_id and p.username is not null)
    and not private.is_deleting(p_user_id);
$$;
revoke all on function private.is_member(uuid) from public;

create function private.is_blocked(a uuid, b uuid)
returns boolean
language sql
volatile
set search_path = ''
as $$
  select exists (
    select 1 from public.blocks k
    where (k.blocker_id = a and k.blocked_id = b) or (k.blocker_id = b and k.blocked_id = a)
  );
$$;
revoke all on function private.is_blocked(uuid, uuid) from public;

-- Holds the caller and one other person until commit. False unless both are members.
create function private.hold_pair(p_caller uuid, p_other uuid)
returns boolean
language plpgsql
volatile
set search_path = ''
as $$
begin
  if p_caller is null or p_other is null or p_caller = p_other then
    return false;
  end if;
  perform 1 from auth.users u where u.id in (p_caller, p_other) order by u.id for key share;
  perform pg_advisory_xact_lock(hashtextextended(
    'traydaye.pair:' || least(p_caller, p_other) || ':' || greatest(p_caller, p_other), 0));
  return private.is_member(p_caller) and private.is_member(p_other);
end;
$$;
revoke all on function private.hold_pair(uuid, uuid) from public;

-- Counts one use. False once the limit for the window is reached.
create function private.within_limit(p_user_id uuid, p_action text, p_limit integer, p_window interval)
returns boolean
language plpgsql
volatile
set search_path = ''
as $$
declare
  v_used integer;
begin
  insert into private.member_limits as m (user_id, action, window_start, used)
  values (p_user_id, p_action, clock_timestamp(), 1)
  on conflict (user_id, action) do update set
    used = case when m.window_start <= clock_timestamp() - p_window then 1 else least(m.used, p_limit) + 1 end,
    window_start = case when m.window_start <= clock_timestamp() - p_window then clock_timestamp() else m.window_start end
  returning m.used into v_used;
  return v_used <= p_limit;
end;
$$;
revoke all on function private.within_limit(uuid, text, integer, interval) from public;

-- Everything one member may see of another, with how the caller stands to them: none, sent,
-- received or friends. Nothing for someone the caller can't see.
create function private.people(p_caller uuid)
returns table (id uuid, first_name text, last_name text, username text, relation text, since timestamptz)
language sql
volatile
set search_path = ''
as $$
  select p.id, p.first_name, p.last_name, p.username,
    case
      when f.status is null then 'none'
      when f.status = 'accepted' then 'friends'
      when f.requester_id = p_caller then 'sent'
      else 'received'
    end,
    coalesce(f.responded_at, f.created_at)
  from public.profiles p
  left join public.friendships f
    on (f.requester_id = p_caller and f.addressee_id = p.id) or (f.addressee_id = p_caller and f.requester_id = p.id)
  where p.id <> p_caller
    and private.is_member(p_caller)
    and private.is_member(p.id)
    and not private.is_blocked(p_caller, p.id);
$$;
revoke all on function private.people(uuid) from public;

create function private.card(p_id uuid, p_first text, p_last text, p_username text, p_relation text)
returns jsonb
language sql
immutable
set search_path = ''
as $$
  select jsonb_build_object('id', p_id, 'first_name', p_first, 'last_name', p_last, 'username', p_username, 'relation', p_relation);
$$;
revoke all on function private.card(uuid, text, text, text, text) from public;

-- Finding people -------------------------------------------------------------------------------------

-- From the start of a first name, last name, full name or username, ignoring capitals. At least 2
-- characters, at most 20 people, at most 60 searches a minute. The text is not kept or logged.
create function public.search_members(p_query text)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_caller uuid := auth.uid();
  v_query text := lower(ltrim(private.clean_name(left(p_query, 100)), '@'));
begin
  if not private.is_member(v_caller) then
    return jsonb_build_object('status', 'not_member');
  end if;
  if char_length(coalesce(v_query, '')) < 2 then
    return jsonb_build_object('status', 'too_short');
  end if;
  if not private.within_limit(v_caller, 'search', 60, '1 minute') then
    return jsonb_build_object('status', 'rate_limited');
  end if;
  return jsonb_build_object('status', 'ok', 'people', coalesce((
    select jsonb_agg(private.card(x.id, x.first_name, x.last_name, x.username, x.relation) order by x.place)
    from (
      select q.*, row_number() over (order by q.username <> v_query, lower(q.first_name), lower(q.last_name), q.username) as place
      from private.people(v_caller) q
      where starts_with(lower(q.first_name), v_query)
        or starts_with(lower(q.last_name), v_query)
        or starts_with(lower(q.first_name || ' ' || q.last_name), v_query)
        or starts_with(q.username, v_query)
      order by place
      limit 20
    ) x
  ), '[]'::jsonb));
end;
$$;

-- One person, or null if the caller can't see them.
create function public.member_card(p_id uuid)
returns jsonb
language sql
volatile
security definer
set search_path = ''
as $$
  select private.card(q.id, q.first_name, q.last_name, q.username, q.relation) from private.people(auth.uid()) q where q.id = p_id;
$$;

-- {"friends": [...], "received": [...], "sent": [...]}
create function public.my_connections()
returns jsonb
language sql
volatile
security definer
set search_path = ''
as $$
  with mine as (select * from private.people(auth.uid()) q where q.relation <> 'none')
  select jsonb_build_object(
    'friends', coalesce(jsonb_agg(private.card(id, first_name, last_name, username, relation) order by lower(first_name), lower(last_name), username) filter (where relation = 'friends'), '[]'::jsonb),
    'received', coalesce(jsonb_agg(private.card(id, first_name, last_name, username, relation) order by since desc, id) filter (where relation = 'received'), '[]'::jsonb),
    'sent', coalesce(jsonb_agg(private.card(id, first_name, last_name, username, relation) order by since desc, id) filter (where relation = 'sent'), '[]'::jsonb)
  ) from mine;
$$;

-- Friends --------------------------------------------------------------------------------------------

-- sent | received (they asked first: the caller can accept) | friends | not_found | rate_limited.
-- Asking someone who has already asked never makes the two friends by itself.
create function public.send_friend_request(p_other uuid)
returns text
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_caller uuid := auth.uid();
  v_relation text;
begin
  if not private.hold_pair(v_caller, p_other) then
    return 'not_found';
  end if;
  select q.relation into v_relation from private.people(v_caller) q where q.id = p_other;
  if v_relation is null then
    return 'not_found';
  elsif v_relation <> 'none' then
    return v_relation;
  end if;
  if not private.within_limit(v_caller, 'request', 30, '1 hour') then
    return 'rate_limited';
  end if;
  insert into public.friendships (requester_id, addressee_id) values (v_caller, p_other);
  return 'sent';
end;
$$;

-- Only the person who was asked can answer. friends | declined | not_found (withdrawn, or gone).
create function public.answer_friend_request(p_other uuid, p_accept boolean)
returns text
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_caller uuid := auth.uid();
  v_relation text;
begin
  if p_accept is null or not private.hold_pair(v_caller, p_other) then
    return 'not_found';
  end if;
  select q.relation into v_relation from private.people(v_caller) q where q.id = p_other;
  if v_relation = 'friends' then
    return 'friends';
  elsif v_relation is distinct from 'received' then
    return 'not_found';
  end if;
  if p_accept then
    update public.friendships set status = 'accepted', responded_at = now()
    where requester_id = p_other and addressee_id = v_caller;
    return 'friends';
  end if;
  delete from public.friendships where requester_id = p_other and addressee_id = v_caller;
  return 'declined';
end;
$$;

-- Withdraws the caller's own request: none | friends (accepted meanwhile, and left alone).
create function public.cancel_friend_request(p_other uuid)
returns text
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_caller uuid := auth.uid();
begin
  if private.hold_pair(v_caller, p_other) then
    delete from public.friendships where requester_id = v_caller and addressee_id = p_other and status = 'pending';
    if exists (select 1 from private.people(v_caller) q where q.id = p_other and q.relation = 'friends') then
      return 'friends';
    end if;
  end if;
  return 'none';
end;
$$;

-- Ends a friendship, whoever asked for it. The other person isn't told.
create function public.remove_friend(p_other uuid)
returns text
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_caller uuid := auth.uid();
begin
  if private.hold_pair(v_caller, p_other) then
    delete from public.friendships
    where status = 'accepted'
      and ((requester_id = v_caller and addressee_id = p_other) or (requester_id = p_other and addressee_id = v_caller));
    if found then
      perform private.close_welcome(v_caller, p_other);
    end if;
  end if;
  return 'none';
end;
$$;

-- After a block, or a friendship with San that has ended, only a new request can bring San and a
-- member together, so an offer still waiting for an answer is closed.
create function private.close_welcome(a uuid, b uuid)
returns void
language sql
volatile
set search_path = ''
as $$
  update public.profiles p set welcome_answered_at = now()
  from private.welcome_friend w
  where p.id in (a, b) and w.user_id in (a, b) and p.id <> w.user_id and p.welcome_answered_at is null;
$$;
revoke all on function private.close_welcome(uuid, uuid) from public;

-- The welcome offer ------------------------------------------------------------------------------------

-- San, or null once answered, for San, and while San can't be offered.
create function public.welcome_offer()
returns jsonb
language sql
volatile
security definer
set search_path = ''
as $$
  select private.card(q.id, q.first_name, q.last_name, q.username, q.relation)
  from private.welcome_friend w
  join private.people(auth.uid()) q on q.id = w.user_id
  join public.profiles me on me.id = auth.uid()
  where me.welcome_answered_at is null and q.relation <> 'friends';
$$;

-- Once per member. Yes makes the two friends straight away, because San has agreed in advance.
-- p_person is who the app showed: if San's setting has changed since, the answer isn't used.
-- friends | declined | answered (before) | not_found (not offered now; nothing is recorded).
create function public.answer_welcome(p_person uuid, p_accept boolean)
returns text
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_caller uuid := auth.uid();
  v_san uuid;
begin
  select w.user_id into v_san from private.welcome_friend w;
  if p_accept is null or p_person is distinct from v_san
     or not private.hold_pair(v_caller, v_san) then
    return 'not_found';
  end if;
  -- Looked at again after waiting for the pair: the setting is held, and there is no block.
  perform 1 from private.welcome_friend w where w.user_id = v_san for share;
  if not found or private.is_blocked(v_caller, v_san) then
    return 'not_found';
  end if;
  update public.profiles set welcome_answered_at = now() where id = v_caller and welcome_answered_at is null;
  if not found then
    return 'answered';
  end if;
  if not p_accept then
    return 'declined';
  end if;
  -- A request already waiting between them, either way, becomes the friendship.
  update public.friendships set status = 'accepted', responded_at = now()
  where status = 'pending'
    and ((requester_id = v_caller and addressee_id = v_san) or (requester_id = v_san and addressee_id = v_caller));
  if not found then
    insert into public.friendships (requester_id, addressee_id, status, responded_at)
    values (v_caller, v_san, 'accepted', now())
    on conflict do nothing;
  end if;
  return 'friends';
end;
$$;

-- Blocking ---------------------------------------------------------------------------------------------

-- Ends any friendship or request at once. blocked | not_found. Someone who has blocked the caller is
-- not_found, like someone who isn't there, so blocking them can't bring their name back into view.
create function public.block_member(p_other uuid)
returns text
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_caller uuid := auth.uid();
begin
  if not private.hold_pair(v_caller, p_other) then
    return 'not_found';
  end if;
  -- A statement of its own, so it sees a block that was made while this call waited for the pair.
  if exists (select 1 from public.blocks k where k.blocker_id = p_other and k.blocked_id = v_caller) then
    return 'not_found';
  end if;
  insert into public.blocks (blocker_id, blocked_id) values (v_caller, p_other) on conflict do nothing;
  delete from public.friendships
  where (requester_id = v_caller and addressee_id = p_other) or (requester_id = p_other and addressee_id = v_caller);
  perform private.close_welcome(v_caller, p_other);
  return 'blocked';
end;
$$;

-- Lets the two find each other again. It brings no friendship back.
create function public.unblock_member(p_other uuid)
returns text
language plpgsql
volatile
security definer
set search_path = ''
as $$
begin
  if private.hold_pair(auth.uid(), p_other) then
    delete from public.blocks where blocker_id = auth.uid() and blocked_id = p_other;
  end if;
  return 'unblocked';
end;
$$;

-- The people the caller has blocked. Nobody can ask who has blocked them.
create function public.my_blocks()
returns jsonb
language sql
volatile
security definer
set search_path = ''
as $$
  select coalesce(jsonb_agg(private.card(p.id, p.first_name, p.last_name, p.username, 'blocked') order by k.created_at desc, p.id), '[]'::jsonb)
  from public.blocks k join public.profiles p on p.id = k.blocked_id
  where k.blocker_id = auth.uid() and private.is_member(auth.uid()) and private.is_member(p.id);
$$;

-- Reporting ----------------------------------------------------------------------------------------------

-- reported | not_found | invalid_reason | rate_limited. The person reported isn't told. Someone the
-- caller has blocked can still be reported; someone who has blocked the caller can't be seen.
create function public.report_member(p_other uuid, p_reason text)
returns text
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_caller uuid := auth.uid();
begin
  if p_reason is null or not (p_reason = any (enum_range(null::public.report_reason)::text[])) then
    return 'invalid_reason';
  end if;
  if not private.hold_pair(v_caller, p_other) then
    return 'not_found';
  end if;
  -- A statement of its own, so it sees a block that was made while this call waited for the pair.
  if exists (select 1 from public.blocks k where k.blocker_id = p_other and k.blocked_id = v_caller) then
    return 'not_found';
  end if;
  if not private.within_limit(v_caller, 'report', 20, '1 hour') then
    return 'rate_limited';
  end if;
  insert into public.reports (reporter_id, reported_user_id, reason)
  values (v_caller, p_other, p_reason::public.report_reason)
  on conflict do nothing;
  return 'reported';
end;
$$;

-- Signed-in callers only.
do $$
declare
  f regprocedure;
begin
  foreach f in array array[
    'public.search_members(text)', 'public.member_card(uuid)', 'public.my_connections()',
    'public.send_friend_request(uuid)', 'public.answer_friend_request(uuid, boolean)',
    'public.cancel_friend_request(uuid)', 'public.remove_friend(uuid)', 'public.welcome_offer()',
    'public.answer_welcome(uuid, boolean)', 'public.block_member(uuid)', 'public.unblock_member(uuid)',
    'public.my_blocks()', 'public.report_member(uuid, text)'
  ]::regprocedure[] loop
    execute format('revoke all on function %s from public, anon', f);
    execute format('grant execute on function %s to authenticated', f);
  end loop;
end;
$$;
