-- Slice 02b, Codex review 3, findings 2 and 3. Applied migrations are not edited (rule 8).
--
-- Finding 2: a photo could still go to Gemini after its tray or account had been deleted, if the
-- check had already picked it up. Now privacy-check asks start_send just before it sends. That
-- refuses once deletion has begun, and otherwise records until when the photo may be in transit.
-- Deletion isn't confirmed before then, or before end_send says the request is over.

alter table public.privacy_checks add column sending_until timestamptz;

-- How many milliseconds are left to send the photo and get an answer. Null: don't send it.
create function public.start_send(p_claim uuid)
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
revoke all on function public.start_send(uuid) from public, anon, authenticated;
grant execute on function public.start_send(uuid) to service_role;

-- The request to Gemini is over, whatever came of it.
create function public.end_send(p_claim uuid)
returns void
language sql
volatile
security definer
set search_path = ''
as $$
  update public.privacy_checks set sending_until = clock_timestamp()
  where claim = p_claim and sending_until > clock_timestamp();
$$;
revoke all on function public.end_send(uuid) from public, anon, authenticated;
grant execute on function public.end_send(uuid) to service_role;

create function private.is_sending(p_tray_id uuid)
returns boolean
language sql
volatile
set search_path = ''
as $$
  select exists (
    select 1 from public.privacy_checks c where c.tray_id = p_tray_id and c.sending_until > clock_timestamp()
  );
$$;
revoke all on function private.is_sending(uuid) from public;

-- For a frozen account, which can't start another: whether one of its photos is still being sent.
create function public.account_is_sending(p_user_id uuid)
returns boolean
language sql
volatile
security definer
set search_path = ''
as $$
  select exists (select 1 from public.trays t where t.owner_id = p_user_id and private.is_sending(t.id));
$$;
revoke all on function public.account_is_sending(uuid) from public, anon, authenticated;
grant execute on function public.account_is_sending(uuid) to service_role;

-- As before, but a deleted tray's hidden row also stays while its photo is being sent.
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
    where d.status = 'deleting' and not private.is_sending(d.id)
      and not private.photo_exists(private.tray_path(d.owner_id, d.id))
    for update skip locked
  );
  perform private.expire_checks();
  update public.trays t
  set photo_purged_at = now(),
      purge_reason = case t.status when 'blocked' then 'unsafe'::public.tray_purge_reason else 'check_expired'::public.tray_purge_reason end
  where t.id in (
    select e.id from public.trays e
    where e.photo_purged_at is null
      and (e.status = 'blocked' or (e.status = 'check_failed' and e.check_cutoff_at <= now()))
      and not private.photo_exists(private.tray_path(e.owner_id, e.id))
    for update skip locked
  );
end;
$$;

-- Finding 3: a retry takes the tray's lock first, and only then looks at the clock.
create or replace function private.run_privacy_checks()
returns integer
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_id uuid;
  v_owner uuid;
  v_tray public.trays%rowtype;
  v_attempt smallint;
  v_started integer := 0;
begin
  perform private.expire_checks();

  for v_id in
    select t.id from public.trays t
    join public.privacy_checks c on c.tray_id = t.id and c.result is null
    where t.status = 'checking'
      and private.check_deadline(c.started_at, t.check_cutoff_at) <= clock_timestamp()
  loop
    select * into v_tray from public.trays t where t.id = v_id and t.status = 'checking' for update;
    continue when not found;
    -- The attempt may have been claimed meanwhile, which restarts its 15 seconds.
    select c.attempt into v_attempt from public.privacy_checks c
    where c.tray_id = v_id and c.result is null
      and private.check_deadline(c.started_at, v_tray.check_cutoff_at) <= clock_timestamp();
    continue when not found;
    perform private.fail_check(v_tray, v_attempt, 'timeout', null, null);
  end loop;

  for v_id, v_owner in
    select t.id, t.owner_id from public.trays t
    where t.status = 'check_failed' and t.next_check_at <= clock_timestamp()
      and t.check_cutoff_at > clock_timestamp() and t.photo_purged_at is null
      and not private.is_deleting(t.owner_id)
    order by t.next_check_at
    limit 20
  loop
    continue when not private.hold_live_member(v_owner);
    select * into v_tray from public.trays t where t.id = v_id for update;
    continue when not found or v_tray.status <> 'check_failed' or v_tray.photo_purged_at is not null
      or v_tray.next_check_at is null or v_tray.next_check_at > clock_timestamp()
      or v_tray.check_cutoff_at <= clock_timestamp();
    perform private.start_check(v_id);
    v_started := v_started + 1;
  end loop;
  return v_started;
end;
$$;
