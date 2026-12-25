-- Slice 02b, Codex review 5, findings 2, 3 and 5. Applied migrations are not edited (rule 8).

-- Finding 3: a retake gives an entry a new ID, and another of the member's phones may still have the
-- old one on screen. Deleting by an old ID now deletes the entry as it is, not just what is left of
-- its first photo. Only IDs are kept, and they go with the account.
create table private.replaced_trays (
  old_id uuid primary key,
  owner_id uuid not null references auth.users (id) on delete cascade,
  -- Always the newest, however many times the entry has been retaken.
  new_id uuid not null
);
create index replaced_trays_new on private.replaced_trays (new_id);
alter table private.replaced_trays enable row level security;
revoke all on table private.replaced_trays from public, anon, authenticated;

-- Every retake is recorded in the statement that settles it: finish_tray clears retake_of only when
-- the new row takes the entry over.
create function private.record_retake()
returns trigger
language plpgsql
volatile
security definer
set search_path = ''
as $$
begin
  update private.replaced_trays set new_id = new.id where new_id = old.retake_of;
  insert into private.replaced_trays (old_id, owner_id, new_id) values (old.retake_of, new.owner_id, new.id);
  return new;
end;
$$;
revoke all on function private.record_retake() from public;
create trigger record_retake
after update of retake_of on public.trays
for each row when (old.retake_of is not null and new.retake_of is null)
execute function private.record_retake();

-- As before, on the newest version of the entry.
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

-- For delete-tray, after begin_tray_deletion: the photo of every version of the entry that isn't
-- completely gone. The deletion is confirmed only when there are none.
create function public.entry_leftovers(p_user_id uuid, p_tray_id uuid)
returns setof text
language sql
volatile
security definer
set search_path = ''
as $$
  with newest as (
    select coalesce(
      (select r.new_id from private.replaced_trays r where r.old_id = p_tray_id and r.owner_id = p_user_id),
      p_tray_id) as id
  ), versions as (
    select n.id from newest n
    union
    select r.old_id from private.replaced_trays r join newest n on r.new_id = n.id where r.owner_id = p_user_id
  )
  select private.tray_path(p_user_id, v.id) from versions v
  where exists (select 1 from public.trays t where t.id = v.id and t.owner_id = p_user_id)
     or exists (
       select 1 from storage.objects o
       where o.bucket_id = 'tray-photos' and o.name = private.tray_path(p_user_id, v.id)
     );
$$;
revoke all on function public.entry_leftovers(uuid, uuid) from public, anon, authenticated;
grant execute on function public.entry_leftovers(uuid, uuid) to service_role;

-- Finding 5: after a retake that wasn't saved, whether trying again could ever work.
create function public.is_retakeable(p_user_id uuid, p_tray_id uuid)
returns boolean
language sql
volatile
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.trays t where t.id = p_tray_id and t.owner_id = p_user_id and private.can_retake(t)
  );
$$;
revoke all on function public.is_retakeable(uuid, uuid) from public, anon, authenticated;
grant execute on function public.is_retakeable(uuid, uuid) to service_role;

-- Finding 2: privacy-check now reads the time again as it sends the photo. The database also holds
-- off deletion for five seconds after the last moment a photo may be sent, instead of one, unless
-- end_send says sooner that the sending is over.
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
  update public.privacy_checks set sending_until = v_deadline + interval '5 seconds' where claim = p_claim;
  return floor(extract(epoch from v_deadline - clock_timestamp()) * 1000)::integer;
end;
$$;
