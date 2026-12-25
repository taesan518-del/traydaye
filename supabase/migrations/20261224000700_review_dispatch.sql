-- Slice 02b, Codex review 4, findings 2 and 5. Applied migrations are not edited (rule 8).
--
-- Finding 2: privacy-check could be told to go ahead and then send the photo just after its tray or
-- account was frozen. Now deletion can't begin while a photo may be on its way: it is refused with
-- object_in_use (55006), and the delete functions ask again until the photo is out of transit, 16
-- seconds at most. start_send takes the same row locks, so one of the two always sees the other.

-- While an account waits to be deleted, none of its other photos starts to be sent. A hold ends by
-- itself, so a delete-account that stopped half-way leaves nothing blocked.
create table private.send_holds (
  user_id uuid primary key references auth.users (id) on delete cascade,
  held_until timestamptz not null
);
alter table private.send_holds enable row level security;
revoke all on table private.send_holds from public, anon, authenticated;

create function public.hold_sending(p_user_id uuid)
returns void
language sql
volatile
security definer
set search_path = ''
as $$
  insert into private.send_holds (user_id, held_until)
  select u.id, clock_timestamp() + interval '30 seconds' from auth.users u where u.id = p_user_id
  on conflict (user_id) do update set held_until = excluded.held_until;
$$;
revoke all on function public.hold_sending(uuid) from public, anon, authenticated;
grant execute on function public.hold_sending(uuid) to service_role;

create or replace function public.start_send(p_claim uuid)
returns integer
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_tray public.trays%rowtype;
  v_deadline timestamptz;
begin
  select t.* into v_tray from public.trays t
  join public.privacy_checks c on c.tray_id = t.id
  where c.claim = p_claim;
  if not found or not private.hold_live_member(v_tray.owner_id) then
    return null;
  end if;
  if exists (
    select 1 from private.send_holds h where h.user_id = v_tray.owner_id and h.held_until > clock_timestamp()
  ) then
    return null;
  end if;
  select * into v_tray from public.trays t where t.id = v_tray.id for update;
  if not found or v_tray.status <> 'checking' then
    return null;
  end if;
  select private.check_deadline(c.started_at, v_tray.check_cutoff_at) into v_deadline
  from public.privacy_checks c
  where c.claim = p_claim and c.claimed_at is not null and c.result is null and c.sending_until is null;
  if v_deadline is null or v_deadline <= clock_timestamp() then
    return null;
  end if;
  -- One second more than privacy-check allows itself.
  update public.privacy_checks set sending_until = v_deadline + interval '1 second' where claim = p_claim;
  return floor(extract(epoch from v_deadline - clock_timestamp()) * 1000)::integer;
end;
$$;

create or replace function public.begin_tray_deletion(p_user_id uuid, p_tray_id uuid)
returns text
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_key uuid;
begin
  perform 1 from public.trays t where t.id = p_tray_id and t.owner_id = p_user_id for update;
  if found and private.is_sending(p_tray_id) then
    raise exception 'a photo is being sent' using errcode = 'object_in_use';
  end if;
  update public.trays set status = 'deleting'
  where id = p_tray_id and owner_id = p_user_id and saved_at is not null
  returning save_key into v_key;
  if not found then
    return null;
  end if;
  insert into private.deleted_saves (owner_id, save_key) values (p_user_id, v_key)
  on conflict do nothing;
  return private.tray_path(p_user_id, p_tray_id);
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

  delete from private.pending_signups s
  using auth.users u
  where u.id = p_user_id and s.email_hash = private.email_hash(u.email);

  delete from auth.sessions where user_id = p_user_id;
end;
$$;

-- Nothing is being sent once deletion has begun, so there is nothing left to ask about.
drop function public.account_is_sending(uuid);

-- Finding 5: the calendar uses the same two-minute margin as viewable_photos, so that it never
-- picks a photo that can no longer get a link.
create or replace function public.my_log(p_month date)
returns jsonb
language sql
stable
security invoker
set search_path = ''
as $$
  with mine as (
    select t.id, t.procedure_category as category, t.tray_date as day, t.saved_at,
      t.photo_purged_at is null
        and (t.status = 'private' or (t.status in ('checking', 'check_failed') and t.check_cutoff_at > now() + interval '2 minutes')) as has_photo
    from public.trays t
  ),
  days as (
    select m.day, count(*)::int as trays, (array_agg(m.id order by m.has_photo desc, m.saved_at desc, m.id desc))[1] as latest
    from mine m
    where m.day >= date_trunc('month', p_month::timestamp)::date
      and m.day < (date_trunc('month', p_month::timestamp) + interval '1 month')::date
    group by m.day
  ),
  categories as (
    select m.category, count(*)::int as trays
    from mine m
    where extract(year from m.day) = extract(year from p_month)
    group by m.category
  ),
  recent as (
    select m.category, max(m.saved_at) as last_used
    from mine m
    group by m.category
    order by last_used desc
    limit 3
  )
  select jsonb_build_object(
    'total', (select count(*)::int from mine),
    'weeks', (select count(distinct date_trunc('week', m.day::timestamp))::int from mine m),
    'days', coalesce((select jsonb_agg(jsonb_build_object('date', d.day, 'count', d.trays, 'latest', d.latest) order by d.day) from days d), '[]'),
    'categories', coalesce((select jsonb_agg(jsonb_build_object('category', c.category, 'count', c.trays) order by c.trays desc, c.category) from categories c), '[]'),
    'recent', coalesce((select jsonb_agg(r.category order by r.last_used desc) from recent r), '[]')
  );
$$;
