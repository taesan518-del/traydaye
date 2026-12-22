-- Slice 02a: the private log.
--
-- Clients can only read their own saved trays. Every write and every photo goes through an Edge
-- Function, which calls the service-role operations below:
--   save-tray:      reserve_tray -> upload -> finish_tray, or abandon_tray if the upload failed
--   delete-tray:    begin_tray_deletion -> remove the photo -> settle_trays
--   photo-urls:     viewable_photos
--   delete-account: begin_account_deletion -> account_photos until none are left
--   any of them:    photos_to_purge, for photos an earlier request couldn't finish removing
--
-- Locking: an operation on a tray first shares a lock on its owner's auth.users row. Deletion of
-- the account takes that row exclusively, so a tray is never saved in a frozen account. Then the
-- tray's own row is locked, and state is read after that.

create type public.tray_category as enum (
  'exam', 'scale_clean', 'filling', 'endo', 'extraction',
  'crown_bridge', 'denture', 'implant', 'kids', 'other'
);
create type public.tray_status as enum ('uploading', 'checking', 'check_failed', 'deleting');
create type public.tray_purge_reason as enum ('check_expired');

create table public.trays (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users (id) on delete cascade,
  -- Chosen by the app once per save, so repeating a save whose answer was lost adds nothing.
  save_key uuid not null,
  procedure_category public.tray_category not null,
  -- The calendar day in the member's own time zone. A plain date, so travel never moves it.
  tray_date date not null,
  status public.tray_status not null default 'uploading',
  created_at timestamptz not null default clock_timestamp(),
  saved_at timestamptz,
  -- Nothing without a safe privacy check is shown or kept past this (docs/privacy-rules.md).
  check_cutoff_at timestamptz,
  photo_purged_at timestamptz,
  purge_reason public.tray_purge_reason,
  unique (owner_id, save_key),
  constraint trays_saved_state check (
    (status = 'uploading' and saved_at is null)
    or (status in ('checking', 'check_failed') and saved_at is not null)
    or status = 'deleting'
  ),
  constraint trays_cutoff check ((saved_at is null) = (check_cutoff_at is null)),
  constraint trays_purge check ((photo_purged_at is null) = (purge_reason is null))
);
create index trays_owner_date on public.trays (owner_id, tray_date);

alter table public.trays enable row level security;
revoke all on table public.trays from public, anon, authenticated;
grant select (id, procedure_category, tray_date, saved_at, check_cutoff_at, photo_purged_at)
  on public.trays to authenticated;

-- Self only, and only while the account is live: profiles hides a frozen profile from its owner.
create policy trays_select_own on public.trays
for select to authenticated
using (
  owner_id = (select auth.uid())
  and saved_at is not null
  and status <> 'deleting'
  and exists (select 1 from public.profiles p where p.id = (select auth.uid()))
);

-- Private bucket, JPEG only, 1 MB. storage.objects has RLS and gets no policy, so no client can
-- upload, read, list, replace or remove anything.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('tray-photos', 'tray-photos', false, 1048576, array['image/jpeg']);

-- The Log tab in one consistent snapshot. Runs as the caller, so RLS decides what counts.
-- Weeks run Monday to Sunday and are worked out from plain dates: the week that spans New Year
-- counts once, and no time zone is involved.
create function public.my_log(p_month date)
returns jsonb
language sql
stable
security invoker
set search_path = ''
as $$
  with mine as (
    select t.id, t.procedure_category as category, t.tray_date as day, t.saved_at
    from public.trays t
  ),
  days as (
    select m.day, count(*)::int as trays, (array_agg(m.id order by m.saved_at desc, m.id desc))[1] as latest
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
revoke all on function public.my_log(date) from public, anon, authenticated;
grant execute on function public.my_log(date) to authenticated;

-- Helpers -------------------------------------------------------------------------------------

create function private.tray_path(p_owner_id uuid, p_tray_id uuid)
returns text
language sql
immutable
set search_path = ''
as $$
  select p_owner_id::text || '/' || p_tray_id::text || '.jpg';
$$;
revoke all on function private.tray_path(uuid, uuid) from public;

create function private.photo_exists(p_path text)
returns boolean
language sql
volatile
set search_path = ''
as $$
  select exists (select 1 from storage.objects o where o.bucket_id = 'tray-photos' and o.name = p_path);
$$;
revoke all on function private.photo_exists(text) from public;

-- True if this is a joined account that isn't being deleted, and keeps it so until commit.
create function private.hold_live_member(p_user_id uuid)
returns boolean
language plpgsql
volatile
set search_path = ''
as $$
begin
  perform 1 from auth.users u where u.id = p_user_id for key share;
  if not found then
    return false;
  end if;
  return exists (select 1 from public.profiles p where p.id = p_user_id)
    and not private.is_deleting(p_user_id);
end;
$$;
revoke all on function private.hold_live_member(uuid) from public;

-- Saving --------------------------------------------------------------------------------------

-- Returns {"status": reserved | saved, "tray_id"} or {"status": busy | deleted | not_member |
-- invalid_category | invalid_date}. An upload has two minutes; the function gives up long before.
create function public.reserve_tray(p_user_id uuid, p_save_key uuid, p_category text, p_date date)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_id uuid;
  v_tray public.trays%rowtype;
begin
  if not private.hold_live_member(p_user_id) then
    return jsonb_build_object('status', 'not_member');
  end if;
  if p_category is null or not (p_category = any (enum_range(null::public.tray_category)::text[])) then
    return jsonb_build_object('status', 'invalid_category');
  end if;
  -- Today or earlier for the member. UTC+14 is the furthest-ahead time zone.
  if p_date is null or p_date < date '2000-01-01'
     or p_date > (clock_timestamp() at time zone 'UTC' + interval '14 hours')::date then
    return jsonb_build_object('status', 'invalid_date');
  end if;

  insert into public.trays (owner_id, save_key, procedure_category, tray_date)
  values (p_user_id, p_save_key, p_category::public.tray_category, p_date)
  on conflict (owner_id, save_key) do nothing
  returning id into v_id;
  if v_id is not null then
    return jsonb_build_object('status', 'reserved', 'tray_id', v_id);
  end if;

  select * into v_tray from public.trays t
  where t.owner_id = p_user_id and t.save_key = p_save_key
  for update;
  if not found then
    return jsonb_build_object('status', 'busy');
  end if;
  if v_tray.status = 'deleting' then
    return jsonb_build_object('status', 'deleted');
  end if;
  if v_tray.saved_at is not null then
    return jsonb_build_object('status', 'saved', 'tray_id', v_tray.id);
  end if;
  if v_tray.created_at > clock_timestamp() - interval '2 minutes' then
    return jsonb_build_object('status', 'busy');
  end if;

  -- An earlier attempt died part-way. Retire it and start again with a fresh ID.
  update public.trays set status = 'deleting', save_key = gen_random_uuid() where id = v_tray.id;
  insert into public.trays (owner_id, save_key, procedure_category, tray_date)
  values (p_user_id, p_save_key, p_category::public.tray_category, p_date)
  returning id into v_id;
  return jsonb_build_object('status', 'reserved', 'tray_id', v_id);
end;
$$;
revoke all on function public.reserve_tray(uuid, uuid, text, date) from public, anon, authenticated;
grant execute on function public.reserve_tray(uuid, uuid, text, date) to service_role;

-- After the upload. True only if the tray is now saved; otherwise the photo must be removed.
create function public.finish_tray(p_user_id uuid, p_tray_id uuid)
returns boolean
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_tray public.trays%rowtype;
begin
  if not private.hold_live_member(p_user_id) then
    return false;
  end if;
  select * into v_tray from public.trays t
  where t.id = p_tray_id and t.owner_id = p_user_id
  for update;
  if not found or v_tray.status <> 'uploading'
     or v_tray.created_at <= clock_timestamp() - interval '2 minutes'
     or not private.photo_exists(private.tray_path(p_user_id, p_tray_id)) then
    return false;
  end if;
  update public.trays
  set status = 'checking', saved_at = now(), check_cutoff_at = now() + interval '24 hours'
  where id = p_tray_id;
  return true;
end;
$$;
revoke all on function public.finish_tray(uuid, uuid) from public, anon, authenticated;
grant execute on function public.finish_tray(uuid, uuid) to service_role;

-- The upload failed or can't be used. True if the photo should now be removed; false for a saved
-- tray, which is never touched.
create function public.abandon_tray(p_tray_id uuid)
returns boolean
language plpgsql
volatile
security definer
set search_path = ''
as $$
begin
  update public.trays set status = 'deleting' where id = p_tray_id and status = 'uploading';
  return not exists (select 1 from public.trays t where t.id = p_tray_id and t.status <> 'deleting');
end;
$$;
revoke all on function public.abandon_tray(uuid) from public, anon, authenticated;
grant execute on function public.abandon_tray(uuid) to service_role;

-- Deleting ------------------------------------------------------------------------------------

-- Hides the tray at once and returns its photo's path. Null if there is no such tray for this
-- member, which is the same answer whether it is missing or someone else's. Safe to repeat.
create function public.begin_tray_deletion(p_user_id uuid, p_tray_id uuid)
returns text
language plpgsql
volatile
security definer
set search_path = ''
as $$
begin
  update public.trays set status = 'deleting'
  where id = p_tray_id and owner_id = p_user_id and saved_at is not null;
  if not found then
    return null;
  end if;
  return private.tray_path(p_user_id, p_tray_id);
end;
$$;
revoke all on function public.begin_tray_deletion(uuid, uuid) from public, anon, authenticated;
grant execute on function public.begin_tray_deletion(uuid, uuid) to service_role;

-- Finishes whatever has lost its photo: removes deleted trays, and records an expired photo as
-- purged while keeping its log entry. Does nothing while the photo still exists.
create function public.settle_trays()
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
begin
  delete from public.trays t
  where t.id in (
    select d.id from public.trays d
    where d.status = 'deleting' and not private.photo_exists(private.tray_path(d.owner_id, d.id))
    for update skip locked
  );
  update public.trays t
  set status = 'check_failed', photo_purged_at = now(), purge_reason = 'check_expired'
  where t.id in (
    select e.id from public.trays e
    where e.status = 'checking' and e.check_cutoff_at <= now()
      and not private.photo_exists(private.tray_path(e.owner_id, e.id))
    for update skip locked
  );
end;
$$;
revoke all on function public.settle_trays() from public, anon, authenticated;
grant execute on function public.settle_trays() to service_role;

create function public.tray_exists(p_tray_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (select 1 from public.trays t where t.id = p_tray_id);
$$;
revoke all on function public.tray_exists(uuid) from public, anon, authenticated;
grant execute on function public.tray_exists(uuid) to service_role;

-- Every stored photo that nothing may keep: its tray is gone, being deleted or past its cutoff,
-- its upload died, or its owner is being deleted. Worked out from Storage itself, so a photo that
-- arrives late or outlives its row is still found.
create function public.photos_to_purge(p_limit integer)
returns setof text
language plpgsql
volatile
security definer
set search_path = ''
as $$
begin
  update public.trays t set status = 'deleting'
  where t.id in (
    select u.id from public.trays u
    where u.status = 'uploading' and u.created_at < clock_timestamp() - interval '5 minutes'
    for update skip locked
  );
  return query
  select o.name
  from storage.objects o
  where o.bucket_id = 'tray-photos'
    and not exists (
      select 1 from public.trays t
      where private.tray_path(t.owner_id, t.id) = o.name
        and (
          t.status = 'uploading'
          or (t.status = 'checking' and t.check_cutoff_at > now() and not private.is_deleting(t.owner_id))
        )
    )
  order by o.created_at
  limit least(greatest(p_limit, 0), 100);
end;
$$;
revoke all on function public.photos_to_purge(integer) from public, anon, authenticated;
grant execute on function public.photos_to_purge(integer) to service_role;

-- What still stands between a frozen account and its removal: photos to remove, and uploads that
-- were already under way when it froze.
create function public.account_photos(p_user_id uuid)
returns jsonb
language sql
volatile
security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'uploading', exists (
      select 1 from public.trays t
      where t.owner_id = p_user_id and t.status = 'uploading'
        and t.created_at > clock_timestamp() - interval '2 minutes'
    ),
    'paths', coalesce((
      select jsonb_agg(o.name) from (
        select s.name from storage.objects s
        where s.bucket_id = 'tray-photos' and starts_with(s.name, p_user_id::text || '/')
        limit 100
      ) o
    ), '[]')
  );
$$;
revoke all on function public.account_photos(uuid) from public, anon, authenticated;
grant execute on function public.account_photos(uuid) to service_role;

-- Viewing -------------------------------------------------------------------------------------

-- The caller's own photos that may be shown for the next minute. Anything else is left out, with
-- no hint whether it exists.
create function public.viewable_photos(p_user_id uuid, p_tray_ids uuid[])
returns table (tray_id uuid, path text)
language sql
stable
security definer
set search_path = ''
as $$
  select t.id, private.tray_path(t.owner_id, t.id)
  from public.trays t
  where t.owner_id = p_user_id
    and t.id = any (p_tray_ids)
    and t.status = 'checking'
    and t.check_cutoff_at > now() + interval '60 seconds'
    and exists (select 1 from public.profiles p where p.id = p_user_id)
    and not private.is_deleting(p_user_id);
$$;
revoke all on function public.viewable_photos(uuid, uuid[]) from public, anon, authenticated;
grant execute on function public.viewable_photos(uuid, uuid[]) to service_role;

-- Account cleanup -----------------------------------------------------------------------------

-- As before, but an account whose photos are still in Storage stays (frozen) until they are gone.
-- This job can't delete files; the Edge Functions do that through photos_to_purge.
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
  delete from private.pending_signups s
  where s.reserved_at < v_cutoff
    and not exists (
      select 1 from auth.users u
      where private.email_hash(u.email) = s.email_hash and u.email_confirmed_at is null
    );
  return v_count;
end;
$$;
