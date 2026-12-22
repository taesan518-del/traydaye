-- Slice 02a, Codex review 2, findings 1 and 2. Applied migrations are not edited (rule 8).
--
-- Finding 1: a photo can be recorded in Storage only while its tray is still uploading. Storage
-- records a photo in one transaction at the very end of an upload, however long that took, and this
-- trigger runs inside it. So once a tray has been retired or its account removed, no upload can
-- complete. That replaces waiting ten minutes and hoping (migration 20261223000300).
--
-- The trigger shares a lock on the tray's row until Storage commits. Retiring the tray updates that
-- row, so either it waits and then finds the photo, or the upload waits and is then refused.

create function private.guard_tray_photo()
returns trigger
language plpgsql
volatile
security definer
set search_path = ''
as $$
begin
  perform 1 from public.trays t
  where private.tray_path(t.owner_id, t.id) = new.name and t.status = 'uploading'
  for share;
  if not found then
    raise exception 'this tray is not accepting a photo' using errcode = '42501';
  end if;
  return new;
end;
$$;
revoke all on function private.guard_tray_photo() from public;

create trigger guard_tray_photo
before insert on storage.objects
for each row when (new.bucket_id = 'tray-photos')
execute function private.guard_tray_photo();

-- Retiring an unfinished upload frees its save key, so the same save can be tried again at once.
drop function public.abandon_tray(uuid, boolean);
create function public.abandon_tray(p_tray_id uuid)
returns boolean
language plpgsql
volatile
security definer
set search_path = ''
as $$
begin
  update public.trays set status = 'deleting', save_key = gen_random_uuid()
  where id = p_tray_id and status = 'uploading';
  return not exists (select 1 from public.trays t where t.id = p_tray_id and t.status <> 'deleting');
end;
$$;
revoke all on function public.abandon_tray(uuid) from public, anon, authenticated;
grant execute on function public.abandon_tray(uuid) to service_role;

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
  set status = 'checking', saved_at = now(), check_cutoff_at = now() + interval '24 hours'
  where id = p_tray_id;
  return true;
end;
$$;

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

create or replace function public.photos_to_purge(p_limit integer)
returns setof text
language plpgsql
volatile
security definer
set search_path = ''
as $$
begin
  update public.trays t set status = 'deleting', save_key = gen_random_uuid()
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

-- For a frozen account: closes any upload under way, then lists the photos left to remove. When the
-- list is empty it stays empty. Returns nothing for a live account.
drop function public.account_photos(uuid);
create function public.account_photos(p_user_id uuid)
returns setof text
language plpgsql
volatile
security definer
set search_path = ''
as $$
begin
  if not private.is_deleting(p_user_id) then
    raise exception 'account is not being deleted';
  end if;
  update public.trays set status = 'deleting', save_key = gen_random_uuid()
  where owner_id = p_user_id and status = 'uploading';
  return query
  select o.name from storage.objects o
  where o.bucket_id = 'tray-photos' and starts_with(o.name, p_user_id::text || '/')
  limit 100;
end;
$$;
revoke all on function public.account_photos(uuid) from public, anon, authenticated;
grant execute on function public.account_photos(uuid) to service_role;

-- The job that finishes stalled deletions closes their uploads first, for the same reason.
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
  delete from private.pending_signups s
  where s.reserved_at < v_cutoff
    and not exists (
      select 1 from auth.users u
      where private.email_hash(u.email) = s.email_hash and u.email_confirmed_at is null
    );
  return v_count;
end;
$$;

drop function private.upload_may_arrive(public.trays);
drop function private.upload_window();
alter table public.trays drop column upload_settled;
