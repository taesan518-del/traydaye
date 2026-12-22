-- Slice 02a, Codex review 1, findings 1 to 3. Applied migrations are not edited (rule 8).
--   1: an upload whose outcome is unknown is remembered, and account deletion waits for it.
--   2: a scheduled job starts the photo sweep, so nothing depends on somebody using the app.
--   3: the key of a deleted tray is remembered, so a late retry can't bring the tray back.

-- Finding 1: uploads that may still arrive ------------------------------------------------------

-- Set once Storage has clearly answered. Until then the photo could still arrive, for at most
-- private.upload_window() after the reservation. save-tray also cancels an upload after 30 seconds.
alter table public.trays add column upload_settled boolean not null default false;
update public.trays set upload_settled = true where status <> 'uploading';

create function private.upload_window()
returns interval
language sql
immutable
set search_path = ''
as $$
  select interval '10 minutes';
$$;
revoke all on function private.upload_window() from public;

create function private.upload_may_arrive(p_tray public.trays)
returns boolean
language sql
volatile
set search_path = ''
as $$
  select not p_tray.upload_settled and p_tray.created_at > clock_timestamp() - private.upload_window();
$$;
revoke all on function private.upload_may_arrive(public.trays) from public;

-- Finding 3: keys of deleted trays --------------------------------------------------------------

-- Only a random key and whose it was: no photo, category or date. Goes with the account.
create table private.deleted_saves (
  owner_id uuid not null references auth.users (id) on delete cascade,
  save_key uuid not null,
  primary key (owner_id, save_key)
);
alter table private.deleted_saves enable row level security;
revoke all on table private.deleted_saves from public, anon, authenticated;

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

create or replace function public.reserve_tray(p_user_id uuid, p_save_key uuid, p_category text, p_date date)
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
    -- Checked after the insert: the old row goes only after its key was recorded here.
    if exists (select 1 from private.deleted_saves d where d.owner_id = p_user_id and d.save_key = p_save_key) then
      delete from public.trays where id = v_id;
      return jsonb_build_object('status', 'deleted');
    end if;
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

create or replace function public.finish_tray(p_user_id uuid, p_tray_id uuid)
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
  set status = 'checking', upload_settled = true, saved_at = now(), check_cutoff_at = now() + interval '24 hours'
  where id = p_tray_id;
  return true;
end;
$$;

-- p_settled: Storage clearly answered, so the photo can't arrive later. The save key is freed, so
-- the same save can be tried again straight away.
drop function public.abandon_tray(uuid);
create function public.abandon_tray(p_tray_id uuid, p_settled boolean)
returns boolean
language plpgsql
volatile
security definer
set search_path = ''
as $$
begin
  update public.trays
  set status = 'deleting', save_key = gen_random_uuid(), upload_settled = coalesce(p_settled, false)
  where id = p_tray_id and status = 'uploading';
  return not exists (select 1 from public.trays t where t.id = p_tray_id and t.status <> 'deleting');
end;
$$;
revoke all on function public.abandon_tray(uuid, boolean) from public, anon, authenticated;
grant execute on function public.abandon_tray(uuid, boolean) to service_role;

-- As before, but the row of an upload that may still arrive stays until it no longer can.
create or replace function public.settle_trays()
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
    where d.status = 'deleting' and not private.upload_may_arrive(d)
      and not private.photo_exists(private.tray_path(d.owner_id, d.id))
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

create or replace function public.account_photos(p_user_id uuid)
returns jsonb
language sql
volatile
security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'uploading', exists (
      select 1 from public.trays t where t.owner_id = p_user_id and private.upload_may_arrive(t)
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

-- Finding 2: a scheduled sweep --------------------------------------------------------------------

create extension if not exists pg_net;

-- One row. The Edge Functions record their own address here before a photo can exist, so there is
-- nothing to set up by hand. The token proves to sweep-photos that this job sent the request: it is
-- random, works once, and lasts two minutes.
create table private.photo_sweeper (
  only_row boolean primary key default true check (only_row),
  project_url text not null check (project_url ~ '^https?://[^/]+$'),
  token uuid,
  token_expires_at timestamptz
);
alter table private.photo_sweeper enable row level security;
revoke all on table private.photo_sweeper from public, anon, authenticated;

create function public.register_photo_sweeper(p_project_url text)
returns void
language sql
volatile
security definer
set search_path = ''
as $$
  insert into private.photo_sweeper (project_url) values (rtrim(p_project_url, '/'))
  on conflict (only_row) do update set project_url = excluded.project_url
  where private.photo_sweeper.project_url <> excluded.project_url;
$$;
revoke all on function public.register_photo_sweeper(text) from public, anon, authenticated;
grant execute on function public.register_photo_sweeper(text) to service_role;

create function public.claim_photo_sweep(p_token uuid)
returns boolean
language plpgsql
volatile
security definer
set search_path = ''
as $$
begin
  update private.photo_sweeper set token = null, token_expires_at = null
  where token = p_token and token_expires_at > clock_timestamp();
  return found;
end;
$$;
revoke all on function public.claim_photo_sweep(uuid) from public, anon, authenticated;
grant execute on function public.claim_photo_sweep(uuid) to service_role;

-- Asks sweep-photos to run, if there is anything for it to do.
create function private.request_photo_sweep()
returns boolean
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_url text;
  v_token uuid := gen_random_uuid();
begin
  perform public.settle_trays();
  if not exists (select 1 from public.photos_to_purge(1)) then
    return false;
  end if;
  update private.photo_sweeper
  set token = v_token, token_expires_at = clock_timestamp() + interval '2 minutes'
  returning project_url into v_url;
  if v_url is null then
    raise warning 'photos are waiting to be removed, but no function has registered its address';
    return false;
  end if;
  perform net.http_post(
    url := v_url || '/functions/v1/sweep-photos',
    body := jsonb_build_object('token', v_token),
    timeout_milliseconds := 60000
  );
  return true;
end;
$$;
revoke all on function private.request_photo_sweep() from public;

select cron.schedule('sweep-photos', '*/5 * * * *', 'select private.request_photo_sweep();');
