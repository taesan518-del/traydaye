-- Codex review 5 of slice 04, finding 1 (blocker): new members who asked again, because the email was
-- slow, each used up another of their network's 150, so a mixed class could still run out. Now every
-- address, new or a member's, counts once an hour for a network. The limit of 6 emails an hour for a new
-- address stays.

-- `counted` replaces `member`: "<address>:<network>", for an address the network's count includes.
delete from private.code_limits where kind = 'member';
alter table private.code_limits drop constraint code_limits_kind_check;
alter table private.code_limits add constraint code_limits_kind_check check (kind in ('address', 'network', 'counted'));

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

  -- Each address counts once an hour for a network. Asking again about it, because the email is slow or
  -- Auth refused, reveals nothing new and mustn't use up what the rest of a class needs.
  if not exists (
    select 1 from private.code_limits l
    where l.kind = 'counted' and l.subject = v_address || ':' || v_network
      and l.window_start > clock_timestamp() - interval '1 hour'
  ) then
    if private.code_limit_reached('network', v_network) then
      return jsonb_build_object('send', 'network_limit');
    end if;
    perform private.count_code('network', v_network);
    perform private.count_code('counted', v_address || ':' || v_network);
  end if;
  if v_member then
    return jsonb_build_object('send', 'client');
  end if;

  perform private.count_code('address', v_address);
  insert into private.code_sends (email_hash) values (v_hash)
  on conflict (email_hash) do update
    set send_id = excluded.send_id, reserved_at = excluded.reserved_at
  returning send_id into v_send_id;
  return jsonb_build_object('send', 'invite', 'send_id', v_send_id);
end;
$$;

-- As before, for the address only. Its network needs nothing back: trying again isn't counted again.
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
  where l.kind = 'address' and l.subject = encode(v_sent.email_hash, 'hex') and l.window_start <= v_sent.reserved_at;
end;
$$;
alter table private.code_sends drop column network;

-- As before, with the new name.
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
    and l.kind in ('address', 'counted');

  delete from auth.sessions where user_id = p_user_id;
end;
$$;
