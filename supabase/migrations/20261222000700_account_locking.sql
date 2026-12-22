-- Slice 01, Codex re-review (22 Dec 2026), findings 1, 2 and 4.
--
-- One locking rule for everything that creates, joins, previews, freezes or removes an account:
--   1. Take private.lock_accounts(), a single database-wide lock held until commit. Our own steps
--      therefore run one at a time, in some order. They are a few milliseconds each and never
--      wait for Auth or email while holding it, which is ample for a pilot of 20 to 40 people.
--   2. Then lock the auth.users row of the account acted on (hold_user, or the DELETE itself).
--      Supabase Auth can't take lock 1, but it locks this row to verify, sign in or remove a user.
--   3. Only then read state and decide, in new statements, so nothing is decided on stale data.
-- Later locks (invite rows, the per-client guess lock) are always taken after these.
-- docs/data-model.md, "Account and invite locking", lists what each overlap does.
-- Applied migrations are not edited (rule 8).

create function private.lock_accounts()
returns void
language sql
volatile
set search_path = ''
as $$
  select pg_advisory_xact_lock(hashtextextended('traydaye:accounts', 0));
$$;
revoke all on function private.lock_accounts() from public;

-- Locks the Auth user until commit. False if they no longer exist.
create function private.hold_user(p_user_id uuid)
returns boolean
language plpgsql
volatile
set search_path = ''
as $$
begin
  perform 1 from auth.users u where u.id = p_user_id for update;
  return found;
end;
$$;
revoke all on function private.hold_user(uuid) from public;

create function private.email_hash(p_email text)
returns bytea
language sql
immutable
set search_path = ''
as $$
  select extensions.digest(lower(trim(p_email)), 'sha256');
$$;
revoke all on function private.email_hash(text) from public;

-- Pending sign-ups are now keyed by address, reserved before Auth is contacted. The address
-- identifies the unverified Auth user even if the request died before it could record their ID.
-- Nothing is live yet, so rows in progress are dropped rather than converted.
drop function public.prepare_signup(text, text, text);
drop function public.bind_signup(text, text, uuid);
drop table private.pending_signups;

create table private.pending_signups (
  code text primary key references public.cohort_invites (code) on delete cascade,
  email_hash bytea not null unique,
  reserved_at timestamptz not null default clock_timestamp()
);
alter table private.pending_signups enable row level security;
revoke all on table private.pending_signups from public, anon, authenticated;

-- One row per address that was, or is being, sent an invite email. Blocks a second one for a minute.
create table private.code_sends (
  email_hash bytea primary key,
  send_id uuid not null default gen_random_uuid(),
  reserved_at timestamptz not null default clock_timestamp()
);
alter table private.code_sends enable row level security;
revoke all on table private.code_sends from public, anon, authenticated;

-- Removes the Auth user with this address if they never verified it and never joined.
create function private.discard_unverified(p_email_hash bytea)
returns void
language sql
volatile
set search_path = ''
as $$
  delete from auth.users u
  where private.email_hash(u.email) = p_email_hash
    and u.email_confirmed_at is null
    and not exists (select 1 from public.profiles p where p.id = u.id);
$$;
revoke all on function private.discard_unverified(bytea) from public;

-- Reserves the sign-up and the email before redeem-invite asks Auth to send anything. Returns
--   {"status":"ok","send":"invite","send_id":...}  Auth may send one invite email
--   {"status":"ok","send":"client"}  the address is verified: the app asks for a sign-in code
--   {"status":"ok","send":"none"}    this address was sent a code under a minute ago
--   {"status":"ok","send":"wait"}    the same, but that code died when the address was changed
--   {"status":"invalid_invite"} or {"status":"rate_limited"}
-- A different address takes the invite over: the earlier one is removed if it was never
-- verified, and the switch counts as a failed attempt for the client.
create function public.prepare_signup(p_client_key text, p_code text, p_email text)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_code text := private.normalize_code(p_code);
  v_hash bytea := private.email_hash(p_email);
  v_previous bytea;
  v_verified boolean;
  v_recent boolean;
  v_send_id uuid;
begin
  if p_client_key is null or p_client_key = '' or v_hash is null then
    raise exception 'client key and email required';
  end if;

  perform private.lock_accounts();
  perform pg_advisory_xact_lock(hashtextextended('check_invite:' || p_client_key, 0));

  perform 1 from public.cohort_invites i
  where i.code = v_code and i.used_by is null and i.expires_at > now()
  for update;
  if not found then
    return jsonb_build_object('status', 'invalid_invite');
  end if;

  v_verified := exists (
    select 1 from auth.users u
    where private.email_hash(u.email) = v_hash and u.email_confirmed_at is not null
  );
  v_recent := exists (
    select 1 from private.code_sends s
    where s.email_hash = v_hash and s.reserved_at > clock_timestamp() - interval '1 minute'
  );
  if v_recent and not v_verified
     and not exists (select 1 from private.pending_signups s where s.email_hash = v_hash) then
    return jsonb_build_object('status', 'ok', 'send', 'wait');
  end if;

  select s.email_hash into v_previous from private.pending_signups s where s.code = v_code;
  if v_previous <> v_hash then
    if (select count(*) from private.invite_failures f
        where f.client_key = p_client_key and f.failed_at > now() - interval '15 minutes') >= 30 then
      return jsonb_build_object('status', 'rate_limited');
    end if;
    insert into private.invite_failures (client_key) values (p_client_key);
    delete from private.pending_signups where code = v_code;
    perform private.discard_unverified(v_previous);
  end if;

  if v_verified then
    return jsonb_build_object('status', 'ok', 'send', 'client');
  end if;

  -- An address is pending on one invite at a time.
  delete from private.pending_signups where email_hash = v_hash and code <> v_code;
  insert into private.pending_signups (code, email_hash) values (v_code, v_hash)
  on conflict (code) do update set reserved_at = excluded.reserved_at;

  if v_recent then
    return jsonb_build_object('status', 'ok', 'send', 'none');
  end if;

  insert into private.code_sends (email_hash) values (v_hash)
  on conflict (email_hash) do update
    set send_id = excluded.send_id, reserved_at = excluded.reserved_at
  returning send_id into v_send_id;
  return jsonb_build_object('status', 'ok', 'send', 'invite', 'send_id', v_send_id);
end;
$$;
revoke all on function public.prepare_signup(text, text, text) from public, anon, authenticated;
grant execute on function public.prepare_signup(text, text, text) to service_role;

-- After Auth has created or re-invited the user: is this still the sign-up the invite is waiting
-- for? If the address was changed or the invite was used while the email was being sent, the
-- unverified user is removed. Returns {"status": ok | superseded | invalid_invite}.
create function public.bind_signup(p_code text, p_user_id uuid)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_code text := private.normalize_code(p_code);
  v_hash bytea;
  v_pending boolean;
begin
  perform private.lock_accounts();
  perform private.hold_user(p_user_id);
  select private.email_hash(u.email) into v_hash from auth.users u where u.id = p_user_id;

  v_pending := exists (
    select 1
    from private.pending_signups s
    join public.cohort_invites i on i.code = s.code
    where s.email_hash = v_hash and i.used_by is null and i.expires_at > now()
  );
  if not v_pending then
    perform private.discard_unverified(v_hash);
  end if;

  if public.preview_invite(v_code) is null then
    return jsonb_build_object('status', 'invalid_invite');
  end if;
  if v_pending then
    return jsonb_build_object('status', 'ok');
  end if;
  return jsonb_build_object('status', 'superseded');
end;
$$;
revoke all on function public.bind_signup(text, uuid) from public, anon, authenticated;
grant execute on function public.bind_signup(text, uuid) to service_role;

-- Auth reported that the email was not sent: allow another try straight away. Only the attempt
-- that holds the reservation can release it.
create function public.release_signup_send(p_send_id uuid)
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
begin
  perform private.lock_accounts();
  delete from private.code_sends where send_id = p_send_id;
end;
$$;
revoke all on function public.release_signup_send(uuid) from public, anon, authenticated;
grant execute on function public.release_signup_send(uuid) to service_role;

-- Previews for a signed-in caller. A name is returned only to a live, verified user who hasn't
-- joined, checked while their account can't change.
create or replace function public.preview_invite_for(p_client_key text, p_user_id uuid, p_code text)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
begin
  perform private.lock_accounts();
  if p_user_id is null or not private.hold_user(p_user_id) then
    return jsonb_build_object('status', 'no_account');
  end if;
  if private.is_deleting(p_user_id) then
    return jsonb_build_object('status', 'account_deleting');
  end if;
  if exists (select 1 from public.profiles p where p.id = p_user_id) then
    return jsonb_build_object('status', 'already_member');
  end if;
  if not exists (select 1 from auth.users u where u.id = p_user_id and u.email_confirmed_at is not null) then
    return jsonb_build_object('status', 'email_unverified');
  end if;
  return public.check_invite(p_client_key, p_code);
end;
$$;

-- Redemption: unchanged except for the lock and clearing the pending sign-up.
create or replace function public.redeem_invite(
  p_user_id uuid,
  p_code text,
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
  v_code text := private.normalize_code(p_code);
  v_invite public.cohort_invites%rowtype;
  v_existing text;
  v_friend_code text;
  v_pending bytea;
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
    select 1 from auth.users u
    where u.id = p_user_id and u.email_confirmed_at is not null
  ) then
    return jsonb_build_object('status', 'email_unverified');
  end if;

  select p.display_name into v_existing
  from public.profiles p
  where p.id = p_user_id;
  if found then
    return jsonb_build_object('status', 'already_member', 'display_name', v_existing);
  end if;

  if p_app_version is null
     or p_platform is null
     or not (p_app_version = any (enum_range(null::public.app_build)::text[]))
     or not (p_platform = any (enum_range(null::public.client_platform)::text[])) then
    return jsonb_build_object('status', 'invalid_client');
  end if;

  -- Lock the invite. A concurrent redemption of the same code waits here and then sees it used.
  select * into v_invite
  from public.cohort_invites i
  where i.code = v_code
  for update;

  if not found or v_invite.used_by is not null or v_invite.expires_at <= now() then
    return jsonb_build_object('status', 'invalid_invite');
  end if;

  update public.cohort_invites
  set used_by = p_user_id, used_at = now()
  where code = v_code and used_by is null;

  -- The sign-up is over: forget who was pending, and remove them if they never verified.
  delete from private.pending_signups where code = v_code returning email_hash into v_pending;
  perform private.discard_unverified(v_pending);
  delete from private.pending_signups s
  using auth.users u
  where u.id = p_user_id and s.email_hash = private.email_hash(u.email);

  loop
    v_friend_code := private.random_code(8);
    begin
      insert into public.profiles (id, display_name, friend_code)
      values (p_user_id, v_invite.display_name, v_friend_code);
      exit;
    exception when unique_violation then
      if exists (select 1 from public.profiles p where p.id = p_user_id) then
        raise;
      end if;
      -- Friend code collision; try another.
    end;
  end loop;

  insert into public.analytics_delivery (actor_id, event, app_version, platform)
  values (p_user_id, 'sign_up', p_app_version::public.app_build, p_platform::public.client_platform);

  return jsonb_build_object('status', 'redeemed', 'display_name', v_invite.display_name);
end;
$$;

create or replace function public.begin_account_deletion(p_user_id uuid)
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
begin
  perform private.lock_accounts();
  if not private.hold_user(p_user_id) then
    return;
  end if;

  insert into private.account_deletions (user_id) values (p_user_id)
  on conflict (user_id) do nothing;

  update public.profiles
  set deleting_at = coalesce(deleting_at, now())
  where id = p_user_id;

  delete from public.analytics_delivery
  where actor_id = p_user_id and delivered_at is null;

  delete from private.pending_signups s
  using auth.users u
  where u.id = p_user_id and s.email_hash = private.email_hash(u.email);

  delete from auth.sessions where user_id = p_user_id;
end;
$$;

-- Removes people who never joined, an hour after their last sign-up step (created, code sent or
-- signed in), and deletions that stalled for an hour. A joined account is removed only if its
-- owner asked for deletion. If Auth is changing a user, the DELETE waits and re-checks the row.
create or replace function private.cleanup_accounts()
returns integer
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_count integer;
  v_cutoff timestamptz;
begin
  perform private.lock_accounts();
  v_cutoff := clock_timestamp() - interval '1 hour';

  delete from auth.users u
  where (
      greatest(u.created_at, u.invited_at, u.confirmation_sent_at, u.recovery_sent_at, u.last_sign_in_at) < v_cutoff
      and not exists (select 1 from public.profiles p where p.id = u.id)
    )
    or exists (
      select 1 from private.account_deletions d
      where d.user_id = u.id and d.requested_at < v_cutoff
    )
    or exists (
      select 1 from public.profiles p
      where p.id = u.id and p.deleting_at < v_cutoff
    );
  get diagnostics v_count = row_count;

  delete from private.code_sends where reserved_at < clock_timestamp() - interval '1 minute';
  delete from private.pending_signups s
  where s.reserved_at < v_cutoff
    and not exists (
      select 1 from auth.users u
      where private.email_hash(u.email) = s.email_hash and u.email_confirmed_at is null
    );
  return v_count;
end;
$$;

-- Skips rows a check is already deleting, so the purge and a check never wait for each other.
create or replace function private.purge_invite_failures()
returns integer
language sql
volatile
security definer
set search_path = ''
as $$
  with old as (
    select f.ctid from private.invite_failures f
    where f.failed_at <= now() - interval '15 minutes'
    for update skip locked
  ), gone as (
    delete from private.invite_failures f using old where f.ctid = old.ctid returning 1
  )
  select count(*)::int from gone;
$$;

drop function private.lock_account(uuid);
