-- Slice 02b, Codex review 6, finding 2. Applied migrations are not edited (rule 8).
--
-- Deleting an entry now also ends any retake of it that is still being uploaded, and is confirmed
-- only once that photo is gone too.

-- Every ID the entry has had, whichever one is given.
create function private.entry_versions(p_user_id uuid, p_tray_id uuid)
returns setof uuid
language sql
volatile
set search_path = ''
as $$
  with newest as (
    select coalesce(
      (select r.new_id from private.replaced_trays r where r.old_id = p_tray_id and r.owner_id = p_user_id),
      p_tray_id) as id
  )
  select n.id from newest n
  union
  select r.old_id from private.replaced_trays r join newest n on r.new_id = n.id where r.owner_id = p_user_id;
$$;
revoke all on function private.entry_versions(uuid, uuid) from public;

create or replace function public.begin_tray_deletion(p_user_id uuid, p_tray_id uuid)
returns text
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_id uuid;
  v_newest uuid := p_tray_id;
  v_key uuid;
begin
  -- A retake may take the entry over while this waits for its lock, so look again after each wait.
  loop
    v_id := v_newest;
    perform 1 from public.trays t where t.id = v_id and t.owner_id = p_user_id for update;
    select r.new_id into v_newest from private.replaced_trays r
    where r.old_id = p_tray_id and r.owner_id = p_user_id;
    v_newest := coalesce(v_newest, p_tray_id);
    exit when v_newest = v_id;
  end loop;

  if exists (select 1 from public.trays t where t.id = v_id and t.owner_id = p_user_id)
     and private.is_sending(v_id) then
    raise exception 'a photo is being sent' using errcode = 'object_in_use';
  end if;
  -- Retakes still being uploaded, for any version of the entry. This waits for a photo that is being
  -- recorded, and refuses any that comes later (guard_tray_photo).
  update public.trays t set status = 'deleting', save_key = gen_random_uuid()
  where t.owner_id = p_user_id and t.status = 'uploading'
    and t.retake_of in (select private.entry_versions(p_user_id, p_tray_id));
  update public.trays set status = 'deleting'
  where id = v_id and owner_id = p_user_id and saved_at is not null
  returning save_key into v_key;
  if not found then
    return null;
  end if;
  insert into private.deleted_saves (owner_id, save_key) values (p_user_id, v_key)
  on conflict do nothing;
  return private.tray_path(p_user_id, v_id);
end;
$$;

-- As before, and the photos of unfinished retakes. Their rows stay until settle_trays finds the
-- photo gone.
create or replace function public.entry_leftovers(p_user_id uuid, p_tray_id uuid)
returns setof text
language sql
volatile
security definer
set search_path = ''
as $$
  with versions as (
    select v.id from private.entry_versions(p_user_id, p_tray_id) v (id)
  ), photos as (
    select v.id from versions v
    union
    select t.id from public.trays t where t.owner_id = p_user_id and t.retake_of in (select v.id from versions v)
  )
  select private.tray_path(p_user_id, p.id) from photos p
  where exists (select 1 from public.trays t where t.id = p.id and t.owner_id = p_user_id)
     or exists (
       select 1 from storage.objects o
       where o.bucket_id = 'tray-photos' and o.name = private.tray_path(p_user_id, p.id)
     );
$$;

-- As before, with the entry locked first.
create or replace function public.reserve_tray(p_user_id uuid, p_save_key uuid, p_category text, p_date date, p_retake_of uuid default null)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_id uuid;
  v_tray public.trays%rowtype;
  v_entry public.trays%rowtype;
  v_category text := p_category;
  v_date date := p_date;
begin
  if not private.hold_live_member(p_user_id) then
    return jsonb_build_object('status', 'not_member');
  end if;

  -- The entry is always locked before its retakes, here, in finish_tray and in begin_tray_deletion.
  -- So a new retake is either seen by a deletion of the entry, or refused by it.
  perform 1 from public.trays t where t.id = p_retake_of and t.owner_id = p_user_id for share;

  -- A save that is already known is settled first: a retake whose answer was lost has replaced its
  -- entry, so the entry is no longer there to look at.
  select * into v_tray from public.trays t
  where t.owner_id = p_user_id and t.save_key = p_save_key
  for update;
  if found then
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
  end if;

  if p_retake_of is not null then
    select * into v_entry from public.trays t where t.id = p_retake_of and t.owner_id = p_user_id;
    if found and private.can_retake(v_entry) then
      v_category := v_entry.procedure_category::text;
      v_date := v_entry.tray_date;
    elsif exists (select 1 from private.deleted_saves d where d.owner_id = p_user_id and d.save_key = p_save_key) then
      return jsonb_build_object('status', 'deleted');
    else
      return jsonb_build_object('status', 'not_retakeable');
    end if;
  end if;
  if v_category is null or not (v_category = any (enum_range(null::public.tray_category)::text[])) then
    return jsonb_build_object('status', 'invalid_category');
  end if;
  -- Today or earlier for the member. UTC+14 is the furthest-ahead time zone.
  if v_date is null or v_date < date '2000-01-01'
     or v_date > (clock_timestamp() at time zone 'UTC' + interval '14 hours')::date then
    return jsonb_build_object('status', 'invalid_date');
  end if;

  insert into public.trays (owner_id, save_key, procedure_category, tray_date, retake_of)
  values (p_user_id, p_save_key, v_category::public.tray_category, v_date, p_retake_of)
  on conflict (owner_id, save_key) do nothing
  returning id into v_id;
  if v_id is null then
    -- Another copy of this save got in first.
    return jsonb_build_object('status', 'busy');
  end if;
  -- Checked after the insert: the old row goes only after its key was recorded here.
  if exists (select 1 from private.deleted_saves d where d.owner_id = p_user_id and d.save_key = p_save_key) then
    delete from public.trays where id = v_id;
    return jsonb_build_object('status', 'deleted');
  end if;
  return jsonb_build_object('status', 'reserved', 'tray_id', v_id);
end;
$$;

create or replace function public.finish_tray(p_user_id uuid, p_tray_id uuid, p_app_version text, p_platform text)
returns boolean
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_tray public.trays%rowtype;
  v_entry public.trays%rowtype;
begin
  if not private.hold_live_member(p_user_id) then
    return false;
  end if;
  -- The entry first, then the retake. What an upload is for never changes until it is saved here.
  perform 1 from public.trays t
  where t.owner_id = p_user_id
    and t.id = (select u.retake_of from public.trays u where u.id = p_tray_id and u.owner_id = p_user_id)
  for update;
  select * into v_tray from public.trays t
  where t.id = p_tray_id and t.owner_id = p_user_id
  for update;
  if not found or v_tray.status <> 'uploading'
     or v_tray.created_at <= clock_timestamp() - interval '2 minutes'
     or not private.photo_exists(private.tray_path(p_user_id, p_tray_id)) then
    return false;
  end if;

  if v_tray.retake_of is null then
    update public.trays
    set status = 'checking', saved_at = now(), check_cutoff_at = now() + interval '24 hours'
    where id = p_tray_id;
    insert into public.analytics_delivery (actor_id, event, app_version, platform, tray_id, log_id, intent)
    values (p_user_id, 'log', p_app_version::public.app_build, p_platform::public.client_platform,
            p_tray_id, gen_random_uuid(), 'private');
  else
    -- The entry may have been deleted, or retaken on another device, during the upload.
    select * into v_entry from public.trays t
    where t.id = v_tray.retake_of and t.owner_id = p_user_id
    for update;
    if not found or not private.can_retake(v_entry) then
      return false;
    end if;
    update public.trays set status = 'deleting' where id = v_entry.id;
    -- A late copy of the first save must not add the entry again.
    insert into private.deleted_saves (owner_id, save_key) values (p_user_id, v_entry.save_key)
    on conflict do nothing;
    update public.trays
    set status = 'checking', saved_at = v_entry.saved_at, check_cutoff_at = now() + interval '24 hours', retake_of = null
    where id = p_tray_id;
    update public.analytics_delivery set tray_id = p_tray_id where tray_id = v_entry.id and event = 'log';
  end if;
  perform private.start_check(p_tray_id);
  return true;
end;
$$;
