-- Codex review 1 of slice 03, finding 4: finishing a profile made with an invite no longer changes its
-- first name. Everything else in join_traydaye is as it was.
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
