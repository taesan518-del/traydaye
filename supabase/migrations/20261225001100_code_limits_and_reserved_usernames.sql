-- San, 25 Dec 2026: limit code emails for each address and each network, and keep some usernames back.

-- Limits on asking for a code -----------------------------------------------------------------------

-- Counts requests in the hour that starts with the first one. `subject` is the SHA-256 hash of an
-- address, or join's keyed hash of a network. Neither the address nor the network itself is kept.
create table private.code_limits (
  kind text not null check (kind in ('address', 'network')),
  subject text not null,
  window_start timestamptz not null,
  used integer not null check (used >= 0),
  primary key (kind, subject)
);
alter table private.code_limits enable row level security;
revoke all on table private.code_limits from public, anon, authenticated, service_role;

-- So that a send that failed can be taken off its network's count.
alter table private.code_sends add column network text;

-- 6 emails an hour for one address. 150 requests an hour for one network, because a whole class may
-- join on the same Wi-Fi, and the pilot has at most 100 people. Callers hold lock_accounts.
create function private.code_limit_reached(p_kind text, p_subject text)
returns boolean
language sql
volatile
set search_path = ''
as $$
  select exists (
    select 1 from private.code_limits l
    where l.kind = p_kind and l.subject = p_subject
      and l.window_start > clock_timestamp() - interval '1 hour'
      and l.used >= case p_kind when 'address' then 6 else 150 end
  );
$$;
revoke all on function private.code_limit_reached(text, text) from public;

create function private.count_code(p_kind text, p_subject text)
returns void
language sql
volatile
set search_path = ''
as $$
  insert into private.code_limits as l (kind, subject, window_start, used)
  values (p_kind, p_subject, clock_timestamp(), 1)
  on conflict (kind, subject) do update set
    used = case when l.window_start <= clock_timestamp() - interval '1 hour' then 1 else l.used + 1 end,
    window_start = case when l.window_start <= clock_timestamp() - interval '1 hour' then clock_timestamp() else l.window_start end;
$$;
revoke all on function private.count_code(text, text) from public;

-- Reserves the email before `join` asks Auth to send anything. Returns
--   {"send":"invite","send_id":...}  new or unverified address: Auth may send one invite email
--   {"send":"client"}  the address has a verified account: the app asks for a sign-in code
--   {"send":"none"}    this address was sent a code under a minute ago, which still works
--   {"send":"address_limit"}  six emails in the hour; the last one's code still works
--   {"send":"network_limit"}  the network has asked too often. Says nothing about the address.
-- Members' requests count for the network too, so nobody can check a long list of addresses for
-- accounts. Their emails are sent, and limited for each address, by Auth.
drop function public.prepare_signup(text);
create function public.prepare_signup(p_email text, p_network text default null)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_hash bytea := private.email_hash(p_email);
  v_address text := encode(v_hash, 'hex');
  -- Requests whose network isn't known share one count, so leaving it out is no way around the limit.
  v_network text := coalesce(nullif(p_network, ''), 'unknown');
  v_member boolean;
  v_send_id uuid;
begin
  if v_hash is null then
    raise exception 'email required';
  end if;
  perform private.lock_accounts();

  v_member := exists (
    select 1 from auth.users u where private.email_hash(u.email) = v_hash and u.email_confirmed_at is not null
  );
  if not v_member then
    if exists (
      select 1 from private.code_sends s
      where s.email_hash = v_hash and s.reserved_at > clock_timestamp() - interval '1 minute'
    ) then
      return jsonb_build_object('send', 'none');
    end if;
    if private.code_limit_reached('address', v_address) then
      return jsonb_build_object('send', 'address_limit');
    end if;
  end if;

  if private.code_limit_reached('network', v_network) then
    return jsonb_build_object('send', 'network_limit');
  end if;
  perform private.count_code('network', v_network);
  if v_member then
    return jsonb_build_object('send', 'client');
  end if;

  perform private.count_code('address', v_address);
  insert into private.code_sends (email_hash, network) values (v_hash, v_network)
  on conflict (email_hash) do update
    set send_id = excluded.send_id, reserved_at = excluded.reserved_at, network = excluded.network
  returning send_id into v_send_id;
  return jsonb_build_object('send', 'invite', 'send_id', v_send_id);
end;
$$;
revoke all on function public.prepare_signup(text, text) from public, anon, authenticated;
grant execute on function public.prepare_signup(text, text) to service_role;

-- As before, and an email that was never sent isn't counted.
create or replace function public.release_signup_send(p_send_id uuid)
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_sent private.code_sends%rowtype;
begin
  perform private.lock_accounts();
  delete from private.code_sends where send_id = p_send_id returning * into v_sent;
  if not found then
    return;
  end if;
  update private.code_limits l set used = greatest(l.used - 1, 0)
  where l.window_start <= v_sent.reserved_at
    and (l.kind, l.subject) in (('address', encode(v_sent.email_hash, 'hex')), ('network', v_sent.network));
end;
$$;

-- As before, and the address's count goes with the account.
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
  delete from private.code_limits l
  using auth.users u
  where u.id = p_user_id and l.kind = 'address' and l.subject = encode(private.email_hash(u.email), 'hex');

  delete from auth.sessions where user_id = p_user_id;
end;
$$;

-- As before, and counts go once their hour is over.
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
  delete from private.code_limits where window_start <= clock_timestamp() - interval '1 hour';
  return v_count;
end;
$$;

-- Reserved usernames ----------------------------------------------------------------------------------

-- Names that could pass for San or for TrayDaye itself, however they are dressed up: s_a_n, 5an,
-- san1, official_san, adm1n, my_traydaye. Names that only contain one, like sandra or badminton, are
-- free. Read when somebody joins, so it never touches a member's existing username.
create function private.is_reserved_username(p_username text)
returns boolean
language sql
immutable
set search_path = ''
as $$
  -- Without underscores; then also without the digits at the end. Digits that look like letters are
  -- read as those letters, and [il] is there because 1 can be either.
  select coalesce(bool_or(
    n.name ~ '^(san|team|staff|mod|moderator|he[il]p|he[il]pdesk|off[il]c[il]a[il]|secur[il]ty|pr[il]vacy|owner|founder|system|root)+$'
    or n.name ~ '^(adm[il]n|support)'
    or n.name ~ 'traydaye'
    or n.name ~ '^(san|team|the|rea[il]|off[il]c[il]a[il])+(adm[il]n|support)$'
  ), false)
  from (
    select translate(v.plain, '0134578', 'oieastb') as name
    from (values (replace(lower(p_username), '_', '')),
                 (rtrim(replace(lower(p_username), '_', ''), '0123456789'))) as v (plain)
  ) as n;
$$;
revoke all on function private.is_reserved_username(text) from public;

-- For San, in the dashboard: gives a member a username, reserved or not. San joins with any free
-- username, then runs
--   select private.claim_username('their_username', 'san');
create function private.claim_username(p_from text, p_to text)
returns text
language plpgsql
volatile
set search_path = ''
as $$
declare
  v_from text := lower(btrim(p_from));
  v_to text := lower(btrim(p_to));
begin
  perform private.lock_accounts();
  if exists (select 1 from public.profiles p where p.username = v_to) then
    raise exception 'somebody already has the username %', v_to;
  end if;
  update public.profiles set username = v_to where username = v_from;
  if not found then
    raise exception 'no member has the username %', v_from;
  end if;
  return '@' || v_from || ' is now @' || v_to || '.';
end;
$$;
revoke all on function private.claim_username(text, text) from public;

-- As before, without the reserved usernames.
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
  -- Answered like any other name that can't be had. claim_username is the only way to get one.
  if private.is_reserved_username(v_username) then
    return jsonb_build_object('status', 'username_taken');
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
