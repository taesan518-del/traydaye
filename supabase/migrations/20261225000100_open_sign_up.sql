-- Slice 03: open sign-up. Anyone can join with an email address, the code we send it, a first and
-- last name and a unique username (docs/data-model.md, "Open sign-up slice"). Invites go.
--
-- Members, trays, photos and events all stay. This migration deletes no account. Someone who joined
-- with an invite keeps their first name and is asked for a last name and username next time they
-- open the app.
--
-- Locking is unchanged: private.lock_accounts(), then the auth.users row, then read and decide.

-- Names -------------------------------------------------------------------------------------------

alter table public.profiles rename column display_name to first_name;
alter table public.profiles drop constraint profiles_display_name_letters;
alter table public.profiles
  add column last_name text,
  add column username text;
-- 1 to 30 letters, spaces, hyphens and apostrophes, starting with a letter. First names from invites
-- were letters only, so they all fit.
alter table public.profiles
  add constraint profiles_first_name_format check (first_name ~ '^[[:alpha:]][[:alpha:] ''-]{0,29}$'),
  add constraint profiles_last_name_format check (last_name ~ '^[[:alpha:]][[:alpha:] ''-]{0,29}$'),
  add constraint profiles_username_format check (username ~ '^[a-z0-9_]{3,20}$'),
  add constraint profiles_username_key unique (username),
  -- Both are missing only for someone who joined with an invite and hasn't chosen them yet.
  add constraint profiles_names_together check ((last_name is null) = (username is null));

-- Composed letters, straight apostrophes, single spaces, none at the ends.
create function private.clean_name(p_name text)
returns text
language sql
immutable
set search_path = ''
as $$
  select btrim(regexp_replace(translate(normalize(p_name, nfc), '’‘ʼ', ''''''''), '[[:space:]]+', ' ', 'g'));
$$;
revoke all on function private.clean_name(text) from public;

-- Asking for a code -------------------------------------------------------------------------------

-- Reserves the email before `join` asks Auth to send anything. Returns
--   {"send":"invite","send_id":...}  new or unverified address: Auth may send one invite email
--   {"send":"client"}  the address has a verified account: the app asks for a sign-in code
--   {"send":"none"}    this address was sent a code under a minute ago, which still works
drop function public.prepare_signup(text, text, text);
create function public.prepare_signup(p_email text)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_hash bytea := private.email_hash(p_email);
  v_send_id uuid;
begin
  if v_hash is null then
    raise exception 'email required';
  end if;
  perform private.lock_accounts();

  if exists (
    select 1 from auth.users u where private.email_hash(u.email) = v_hash and u.email_confirmed_at is not null
  ) then
    return jsonb_build_object('send', 'client');
  end if;

  insert into private.code_sends (email_hash) values (v_hash)
  on conflict (email_hash) do update
    set send_id = excluded.send_id, reserved_at = excluded.reserved_at
    where private.code_sends.reserved_at <= clock_timestamp() - interval '1 minute'
  returning send_id into v_send_id;
  if v_send_id is null then
    return jsonb_build_object('send', 'none');
  end if;
  return jsonb_build_object('send', 'invite', 'send_id', v_send_id);
end;
$$;
revoke all on function public.prepare_signup(text) from public, anon, authenticated;
grant execute on function public.prepare_signup(text) to service_role;

create or replace function public.release_signup_send(p_send_id uuid)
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

-- Joining -------------------------------------------------------------------------------------------

-- Creates the profile and queues the sign_up event in one transaction. For someone who joined with
-- an invite, adds the names they are missing, once, with no second event. Returns {"status": joined |
-- already_member | invalid_name | invalid_username | username_taken | email_unverified |
-- invalid_client | account_deleting}. A taken username says nothing about who has it.
create function public.join_traydaye(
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
  v_constraint text;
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
  if not coalesce(v_first ~ v_name_pattern and v_last ~ v_name_pattern, false) then
    return jsonb_build_object('status', 'invalid_name');
  end if;
  if not coalesce(v_username ~ '^[a-z0-9_]{3,20}$', false) then
    return jsonb_build_object('status', 'invalid_username');
  end if;

  if v_profile.id is not null then
    begin
      update public.profiles set first_name = v_first, last_name = v_last, username = v_username
      where id = p_user_id;
    exception when unique_violation then
      return jsonb_build_object('status', 'username_taken');
    end;
    return jsonb_build_object('status', 'joined');
  end if;

  loop
    begin
      insert into public.profiles (id, first_name, last_name, username, friend_code)
      values (p_user_id, v_first, v_last, v_username, private.random_code(8));
      exit;
    exception when unique_violation then
      get stacked diagnostics v_constraint = constraint_name;
      if v_constraint = 'profiles_username_key' then
        return jsonb_build_object('status', 'username_taken');
      elsif v_constraint <> 'profiles_friend_code_key' then
        raise;
      end if;
      -- Friend code collision; try another.
    end;
  end loop;

  insert into public.analytics_delivery (actor_id, event, app_version, platform)
  values (p_user_id, 'sign_up', p_app_version::public.app_build, p_platform::public.client_platform);

  return jsonb_build_object('status', 'joined');
end;
$$;
revoke all on function public.join_traydaye(uuid, text, text, text, text, text) from public, anon, authenticated;
grant execute on function public.join_traydaye(uuid, text, text, text, text, text) to service_role;

-- Deleting an account and cleaning up -----------------------------------------------------------------

-- As before, without the pending invite. The address's last code went with the account, so its send
-- is forgotten too: somebody who joins again at once is sent a new one.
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

  if exists (select 1 from public.trays t where t.owner_id = p_user_id and private.is_sending(t.id)) then
    raise exception 'a photo is being sent' using errcode = 'object_in_use';
  end if;

  insert into private.account_deletions (user_id) values (p_user_id)
  on conflict (user_id) do nothing;

  update public.profiles
  set deleting_at = coalesce(deleting_at, now())
  where id = p_user_id;

  delete from public.analytics_delivery
  where actor_id = p_user_id and delivered_at is null;

  delete from private.code_sends s
  using auth.users u
  where u.id = p_user_id and s.email_hash = private.email_hash(u.email);

  delete from auth.sessions where user_id = p_user_id;
end;
$$;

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

  update public.trays t set status = 'deleting', save_key = gen_random_uuid()
  where t.status = 'uploading' and private.is_deleting(t.owner_id);

  delete from auth.users u
  where (
    (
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
    )
  )
  and not exists (
    select 1 from storage.objects o
    where o.bucket_id = 'tray-photos' and starts_with(o.name, u.id::text || '/')
  );
  get diagnostics v_count = row_count;

  delete from private.code_sends where reserved_at < clock_timestamp() - interval '1 minute';
  return v_count;
end;
$$;

-- Invites go -------------------------------------------------------------------------------------------

select cron.unschedule('purge-invite-failures');
drop function public.redeem_invite(uuid, text, text, text);
drop function public.bind_signup(text, uuid);
drop function public.preview_invite_for(text, uuid, text);
drop function public.check_invite(text, text);
drop function public.preview_invite(text);
drop function private.discard_unverified(bytea);
drop function private.purge_invite_failures();
drop function private.issue_invite(text, timestamptz);
drop table private.pending_signups;
drop table private.invite_failures;
drop table private.issued_invite_codes;
-- Its trigger goes with it. A used invite holds nothing the member's profile doesn't.
drop table public.cohort_invites;
drop function private.record_issued_invite();
drop function private.invite_code_hash(text);
drop function private.normalize_code(text);

comment on table public.profiles is
  'One row per live member. Created only by join_traydaye; removed only by the account cascade.';
