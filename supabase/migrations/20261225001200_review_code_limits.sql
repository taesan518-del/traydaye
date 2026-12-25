-- Codex review 4 of slice 04.
--
-- Finding 1 (blocker): a member who asks again counts for their network once an hour, not every time.
-- Supabase Auth sends members' codes, and lets one network ask 30 times in 5 minutes. A class of
-- returning members could be refused by Auth, try again, and use up the network's hour between them.
-- Asking again about the same address tells nobody anything new, so it needs no second count.

-- `member` marks a member's address, by its hash, as counted for a network: "<address>:<network>".
alter table private.code_limits drop constraint code_limits_kind_check;
alter table private.code_limits add constraint code_limits_kind_check check (kind in ('address', 'network', 'member'));

create or replace function public.prepare_signup(p_email text, p_network text default null)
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

  if v_member and exists (
    select 1 from private.code_limits l
    where l.kind = 'member' and l.subject = v_address || ':' || v_network
      and l.window_start > clock_timestamp() - interval '1 hour'
  ) then
    return jsonb_build_object('send', 'client');
  end if;
  if private.code_limit_reached('network', v_network) then
    return jsonb_build_object('send', 'network_limit');
  end if;
  perform private.count_code('network', v_network);
  if v_member then
    perform private.count_code('member', v_address || ':' || v_network);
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

-- As before, and that mark goes with the account too.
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
  where u.id = p_user_id
    and split_part(l.subject, ':', 1) = encode(private.email_hash(u.email), 'hex')
    and l.kind in ('address', 'member');

  delete from auth.sessions where user_id = p_user_id;
end;
$$;

-- Finding 5: 1san, the_san and real_san are kept back too.
create or replace function private.is_reserved_username(p_username text)
returns boolean
language sql
immutable
set search_path = ''
as $$
  -- Without underscores; then also without the digits at either end. Digits that look like letters are
  -- read as those letters, and [il] is there because 1 can be either.
  select coalesce(bool_or(
    n.name ~ '^(the|rea[il])*(san|team|staff|mod|moderator|he[il]p|he[il]pdesk|off[il]c[il]a[il]|secur[il]ty|pr[il]vacy|owner|founder|system|root)+$'
    or n.name ~ '^(adm[il]n|support)'
    or n.name ~ 'traydaye'
    or n.name ~ '^(san|team|the|rea[il]|off[il]c[il]a[il])+(adm[il]n|support)$'
  ), false)
  from (
    select translate(v.plain, '0134578', 'oieastb') as name
    from (values (replace(lower(p_username), '_', '')),
                 (rtrim(replace(lower(p_username), '_', ''), '0123456789')),
                 (ltrim(replace(lower(p_username), '_', ''), '0123456789')),
                 (btrim(replace(lower(p_username), '_', ''), '0123456789'))) as v (plain)
  ) as n;
$$;
