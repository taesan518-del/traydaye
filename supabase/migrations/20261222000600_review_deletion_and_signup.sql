-- Slice 01, Codex review round 1 (22 Dec 2026).
--   Finding 1: a frozen account never sees a display name again.
--   Finding 2: deletion intent is recorded whether or not a profile exists, it is serialized with
--              redemption on the same account, and the freeze revokes every session.
--   Finding 4: new users stay unconfirmed until they enter the emailed code, and each invite
--              holds at most one unconfirmed user.
--   Finding 6: a code that was ever issued never counts as a guess and is never issued again.
-- Applied migrations are not edited (rule 8); changed functions are replaced here.

-- Finding 6: issued codes ---------------------------------------------------------------------

-- Holds only a SHA-256 hash of each code ever issued: no name, account or time.
create table private.issued_invite_codes (
  code_hash bytea primary key
);
alter table private.issued_invite_codes enable row level security;
revoke all on table private.issued_invite_codes from public, anon, authenticated;

create function private.invite_code_hash(p_code text)
returns bytea
language sql
immutable
set search_path = ''
as $$
  select extensions.digest(p_code, 'sha256');
$$;
revoke all on function private.invite_code_hash(text) from public;

insert into private.issued_invite_codes (code_hash)
select private.invite_code_hash(code) from public.cohort_invites
on conflict do nothing;

-- Records every new invite. Inserting a code that was issued before fails with unique_violation,
-- which private.issue_invite already handles by drawing another code.
create function private.record_issued_invite()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into private.issued_invite_codes (code_hash) values (private.invite_code_hash(new.code));
  return new;
end;
$$;
revoke all on function private.record_issued_invite() from public;

create trigger cohort_invites_record_issued
after insert on public.cohort_invites
for each row execute function private.record_issued_invite();

-- Finding 2: deletion intent ------------------------------------------------------------------

create table private.account_deletions (
  user_id uuid primary key references auth.users (id) on delete cascade,
  requested_at timestamptz not null default now()
);
alter table private.account_deletions enable row level security;
revoke all on table private.account_deletions from public, anon, authenticated;

-- Redemption, deletion and sign-up binding for one account take this lock, so they never overlap.
create function private.lock_account(p_user_id uuid)
returns void
language sql
volatile
set search_path = ''
as $$
  select pg_advisory_xact_lock(hashtextextended('redeem_invite:' || p_user_id::text, 0));
$$;
revoke all on function private.lock_account(uuid) from public;

create function private.is_deleting(p_user_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (select 1 from private.account_deletions d where d.user_id = p_user_id)
      or exists (select 1 from public.profiles p where p.id = p_user_id and p.deleting_at is not null);
$$;
revoke all on function private.is_deleting(uuid) from public;

-- For delete-account: has this account's deletion already begun?
create function public.account_deletion_pending(p_user_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.is_deleting(p_user_id);
$$;
revoke all on function public.account_deletion_pending(uuid) from public, anon, authenticated;
grant execute on function public.account_deletion_pending(uuid) to service_role;

-- For the app: the caller's own account only. 'member', 'deleting' or 'none'.
create function public.account_state()
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select case
    when (select auth.uid()) is null then 'none'
    when private.is_deleting((select auth.uid())) then 'deleting'
    when exists (select 1 from public.profiles p where p.id = (select auth.uid())) then 'member'
    else 'none'
  end;
$$;
revoke all on function public.account_state() from public, anon, authenticated;
grant execute on function public.account_state() to authenticated;

-- Step 1 of account deletion: record the intent, freeze the profile if there is one, cancel
-- pending analytics and revoke every session (refresh tokens go with their sessions).
-- Safe to repeat; the first request time is kept.
create or replace function public.begin_account_deletion(p_user_id uuid)
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
begin
  perform private.lock_account(p_user_id);

  if not exists (select 1 from auth.users u where u.id = p_user_id) then
    return;
  end if;

  insert into private.account_deletions (user_id) values (p_user_id)
  on conflict (user_id) do nothing;

  update public.profiles
  set deleting_at = coalesce(deleting_at, now())
  where id = p_user_id;

  delete from public.analytics_delivery
  where actor_id = p_user_id and delivered_at is null;

  delete from auth.sessions where user_id = p_user_id;
end;
$$;

-- Finding 4: pending sign-ups -----------------------------------------------------------------

-- The one unconfirmed (or not yet joined) user an invite is currently being redeemed by.
create table private.pending_signups (
  code text primary key references public.cohort_invites (code) on delete cascade,
  user_id uuid not null unique references auth.users (id) on delete cascade,
  email_sent_at timestamptz not null default now()
);
alter table private.pending_signups enable row level security;
revoke all on table private.pending_signups from public, anon, authenticated;

-- Before redeem-invite asks Auth for anything. Returns
--   {"status":"ok","send":"invite"}  new or unconfirmed email: Auth's invite email carries the code
--   {"status":"ok","send":"client"}  the email already has a confirmed account: the app asks for
--                                    the normal sign-in code
--   {"status":"ok","send":"none"}    the same email was sent a code for this invite under a minute ago
--   {"status":"invalid_invite"}
-- The caller has already passed check_invite.
create function public.prepare_signup(p_client_key text, p_code text, p_email text)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_code text := private.normalize_code(p_code);
  v_user auth.users%rowtype;
begin
  if p_client_key is null or p_client_key = '' then
    raise exception 'client key required';
  end if;

  perform 1 from public.cohort_invites i
  where i.code = v_code and i.used_by is null and i.expires_at > now()
  for update;
  if not found then
    return jsonb_build_object('status', 'invalid_invite');
  end if;

  select * into v_user from auth.users u where lower(u.email) = lower(trim(p_email)) limit 1;

  if found and v_user.email_confirmed_at is not null then
    return jsonb_build_object('status', 'ok', 'send', 'client');
  end if;

  if found and exists (
    select 1 from private.pending_signups s
    where s.code = v_code and s.user_id = v_user.id and s.email_sent_at > now() - interval '1 minute'
  ) then
    return jsonb_build_object('status', 'ok', 'send', 'none');
  end if;

  return jsonb_build_object('status', 'ok', 'send', 'invite');
end;
$$;
revoke all on function public.prepare_signup(text, text, text) from public, anon, authenticated;
grant execute on function public.prepare_signup(text, text, text) to service_role;

-- After Auth has created or re-invited p_user_id. Binds them to the invite. If another user was
-- pending on it, they are replaced: removed if they never verified their email, and the switch
-- counts as a failed attempt for the client, so cycling emails runs into the rate limit.
create function public.bind_signup(p_client_key text, p_code text, p_user_id uuid)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_code text := private.normalize_code(p_code);
  v_previous uuid;
begin
  if p_client_key is null or p_client_key = '' then
    raise exception 'client key required';
  end if;

  perform private.lock_account(p_user_id);

  perform 1 from public.cohort_invites i
  where i.code = v_code and i.used_by is null and i.expires_at > now()
  for update;
  if not found then
    return jsonb_build_object('status', 'invalid_invite');
  end if;

  select s.user_id into v_previous from private.pending_signups s where s.code = v_code;

  if found and v_previous <> p_user_id then
    insert into private.invite_failures (client_key) values (p_client_key);
    delete from private.pending_signups where code = v_code;
    delete from auth.users u
    where u.id = v_previous
      and u.email_confirmed_at is null
      and not exists (select 1 from public.profiles p where p.id = u.id);
  end if;

  delete from private.pending_signups where user_id = p_user_id and code <> v_code;

  insert into private.pending_signups (code, user_id, email_sent_at)
  values (v_code, p_user_id, now())
  on conflict (code) do update set user_id = excluded.user_id, email_sent_at = excluded.email_sent_at;

  return jsonb_build_object('status', 'ok');
end;
$$;
revoke all on function public.bind_signup(text, text, uuid) from public, anon, authenticated;
grant execute on function public.bind_signup(text, text, uuid) to service_role;

-- Finding 6: only codes that were never issued count as failed guesses. ---------------------
create or replace function public.check_invite(p_client_key text, p_code text)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_code text := private.normalize_code(p_code);
  v_name text;
begin
  if p_client_key is null or p_client_key = '' then
    raise exception 'client key required';
  end if;

  -- Serialize checks from one client so a burst can't slip past the count.
  perform pg_advisory_xact_lock(hashtextextended('check_invite:' || p_client_key, 0));

  delete from private.invite_failures
  where client_key = p_client_key and failed_at <= now() - interval '15 minutes';

  if (select count(*) from private.invite_failures where client_key = p_client_key) >= 30 then
    return jsonb_build_object('status', 'rate_limited');
  end if;

  v_name := public.preview_invite(v_code);
  if v_name is not null then
    return jsonb_build_object('status', 'valid', 'display_name', v_name);
  end if;

  -- Used, expired, revoked and deleted-with-account codes were issued, so they are not guesses.
  if not exists (
    select 1 from private.issued_invite_codes c where c.code_hash = private.invite_code_hash(v_code)
  ) then
    insert into private.invite_failures (client_key) values (p_client_key);
  end if;
  return jsonb_build_object('status', 'invalid_invite');
end;
$$;

-- Finding 1: previews for a signed-in caller. A frozen account gets no name. -----------------
create function public.preview_invite_for(p_client_key text, p_user_id uuid, p_code text)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
begin
  if p_user_id is null or private.is_deleting(p_user_id) then
    return jsonb_build_object('status', 'account_deleting');
  end if;
  return public.check_invite(p_client_key, p_code);
end;
$$;
revoke all on function public.preview_invite_for(text, uuid, text) from public, anon, authenticated;
grant execute on function public.preview_invite_for(text, uuid, text) to service_role;

-- Findings 1 and 2: redemption refuses frozen accounts and never returns their name. ---------
-- Adds status account_deleting. Clears the invite's pending sign-up when it is used.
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
begin
  if p_user_id is null then
    return jsonb_build_object('status', 'email_unverified');
  end if;

  -- Serialize with other redemptions and with deletion of the same account.
  perform private.lock_account(p_user_id);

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

  delete from private.pending_signups where code = v_code or user_id = p_user_id;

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

-- Finding 2: cleanup also finishes stalled deletions of accounts without a profile. ----------
create or replace function private.cleanup_accounts()
returns integer
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_count integer;
begin
  delete from auth.users u
  where (
      u.created_at < now() - interval '1 hour'
      and not exists (select 1 from public.profiles p where p.id = u.id)
    )
    or exists (
      select 1 from private.account_deletions d
      where d.user_id = u.id and d.requested_at < now() - interval '1 hour'
    )
    or exists (
      select 1 from public.profiles p
      where p.id = u.id and p.deleting_at < now() - interval '1 hour'
    );
  get diagnostics v_count = row_count;
  return v_count;
end;
$$;
