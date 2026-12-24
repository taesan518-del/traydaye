-- Slice 02b: Retake puts the new photo in the entry whose photo was deleted (San, 24 Dec 2026).
--
-- A retake is a new tray row, so its photo has its own path, its own nine attempts and its own 24
-- hours, and nothing left over from the first photo can touch it. Until it is saved it is a hidden
-- `uploading` row and the first entry is unchanged. finish_tray then swaps the two in one
-- transaction: the new row takes the entry's date, category, time and log event, and the old row
-- goes. The entry is counted once throughout, and there is no second log event.

-- The entry this upload is for. Cleared once it has taken over. Not a foreign key: if the entry goes
-- meanwhile, the retake must fail rather than turn into an entry of its own.
alter table public.trays add column retake_of uuid;
alter table public.trays add constraint trays_retake check (retake_of is null or status in ('uploading', 'deleting'));

-- Only an entry whose photo the privacy rules deleted, or are deleting, can be retaken. Past its
-- cutoff an unchecked photo can no longer pass, whether or not it has been removed yet.
create function private.can_retake(p_tray public.trays)
returns boolean
language sql
volatile
set search_path = ''
as $$
  select p_tray.status = 'blocked'
    or (p_tray.status in ('checking', 'check_failed')
        and (p_tray.photo_purged_at is not null or p_tray.check_cutoff_at <= clock_timestamp()));
$$;
revoke all on function private.can_retake(public.trays) from public;

-- As before, with p_retake_of. The date and category of a retake come from its entry, whatever the
-- app sent. {"status": "not_retakeable"} if there is no such entry for this member, or it already
-- has a new photo.
drop function public.reserve_tray(uuid, uuid, text, date);
create function public.reserve_tray(p_user_id uuid, p_save_key uuid, p_category text, p_date date, p_retake_of uuid default null)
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
revoke all on function public.reserve_tray(uuid, uuid, text, date, uuid) from public, anon, authenticated;
grant execute on function public.reserve_tray(uuid, uuid, text, date, uuid) to service_role;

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

-- Retries are timed from when this photo was saved, which is 24 hours before its cutoff. For a
-- retake that is not saved_at, the time of the entry.
create or replace function private.fail_check(p_tray public.trays, p_attempt smallint, p_result public.check_result, p_model text, p_duration_ms integer)
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_next timestamptz := private.check_due_at(p_tray.check_cutoff_at - interval '24 hours', p_attempt + 1);
begin
  update public.privacy_checks
  set result = p_result, model = p_model, duration_ms = p_duration_ms
  where tray_id = p_tray.id and attempt = p_attempt and result is null;
  update public.trays
  set status = 'check_failed',
      next_check_at = case when greatest(v_next, clock_timestamp()) < check_cutoff_at then v_next end
  where id = p_tray.id and status = 'checking';
end;
$$;
