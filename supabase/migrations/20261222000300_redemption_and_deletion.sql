-- Slice 01: invite redemption, account deletion freeze, and cleanup of incomplete accounts.
-- These functions are called only by the Edge Functions redeem-invite and delete-account,
-- with the service role. The user ID always comes from the verified JWT in the Edge Function,
-- never from a request body.

create function private.normalize_code(p_code text)
returns text
language sql
immutable
set search_path = ''
as $$
  select upper(regexp_replace(coalesce(p_code, ''), '[[:space:]-]', '', 'g'));
$$;
revoke all on function private.normalize_code(text) from public;

-- Returns the invite's display name if the code is unused and unexpired, otherwise null.
-- Missing, used and expired codes give the same result.
create function public.preview_invite(p_code text)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select i.display_name
  from public.cohort_invites i
  where i.code = private.normalize_code(p_code)
    and i.used_by is null
    and i.expires_at > now();
$$;
revoke all on function public.preview_invite(text) from public, anon, authenticated;
grant execute on function public.preview_invite(text) to service_role;

-- Consumes one invite and creates the profile and the sign_up outbox row in one transaction.
-- Returns {"status": ..., "display_name": ...} where status is one of
-- redeemed, already_member, invalid_invite, email_unverified, invalid_client.
create function public.redeem_invite(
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

  -- Serialize redemptions by the same user.
  perform pg_advisory_xact_lock(hashtextextended('redeem_invite:' || p_user_id::text, 0));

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
revoke all on function public.redeem_invite(uuid, text, text, text) from public, anon, authenticated;
grant execute on function public.redeem_invite(uuid, text, text, text) to service_role;

-- Step 1 of account deletion (docs/privacy-rules.md, Deletion): freeze the account and cancel
-- pending analytics. The Edge Function then removes the Auth user, which cascades to the
-- profile, the used invite and the outbox.
create function public.begin_account_deletion(p_user_id uuid)
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
begin
  perform 1 from public.profiles p where p.id = p_user_id for update;

  update public.profiles
  set deleting_at = coalesce(deleting_at, now())
  where id = p_user_id;

  delete from public.analytics_delivery
  where actor_id = p_user_id and delivered_at is null;
end;
$$;
revoke all on function public.begin_account_deletion(uuid) from public, anon, authenticated;
grant execute on function public.begin_account_deletion(uuid) to service_role;

-- Removes Auth users that never finished redemption, and deletions that stalled after the
-- freeze. Both are given an hour first. Returns the number of users removed.
create function private.cleanup_accounts()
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
      select 1 from public.profiles p
      where p.id = u.id and p.deleting_at < now() - interval '1 hour'
    );
  get diagnostics v_count = row_count;
  return v_count;
end;
$$;
revoke all on function private.cleanup_accounts() from public;

create extension if not exists pg_cron;

select cron.schedule(
  'cleanup-accounts',
  '*/15 * * * *',
  'select private.cleanup_accounts();'
);
