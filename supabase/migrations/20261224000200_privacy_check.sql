-- Slice 02b, part 2: the privacy check, the log event and the one-time deletion notice.
--
-- A check attempt is a row in privacy_checks. Creating one posts its random claim to the Edge
-- Function privacy-check, which calls claim_check, asks Gemini, then calls finish_check. A tray is
-- `checking` while an attempt is pending and `check_failed` between attempts. Both count as
-- unchecked: owner only, and deleted at check_cutoff_at. Only finish_check can make a tray
-- `private`, and only before the attempt's deadline and the cutoff.
--
-- Locking, as before: the owner's auth.users row (shared), then the tray, then its attempt.

alter table public.trays
  add column next_check_at timestamptz,
  add column owner_notice_seen_at timestamptz;
alter table public.trays drop constraint trays_saved_state;
alter table public.trays add constraint trays_saved_state check (
  (status = 'uploading' and saved_at is null)
  or (status in ('checking', 'check_failed', 'private', 'blocked') and saved_at is not null)
  or status = 'deleting'
);
alter table public.trays add constraint trays_next_check check (next_check_at is null or status in ('check_failed', 'deleting'));
create index trays_next_check_at on public.trays (next_check_at) where next_check_at is not null;

-- What the owner's app needs to explain a missing photo.
grant select (status, purge_reason, owner_notice_seen_at) on public.trays to authenticated;

-- Attempts --------------------------------------------------------------------------------------

create type public.check_result as enum ('safe', 'unsafe', 'error', 'timeout');
create type public.check_reason as enum ('face', 'screen', 'name', 'xray', 'patient_document');

create table public.privacy_checks (
  tray_id uuid not null references public.trays (id) on delete cascade,
  attempt smallint not null check (attempt between 1 and 9),
  started_at timestamptz not null default clock_timestamp(),
  -- Proves to privacy-check that the database asked for this attempt. Random, and works once.
  claim uuid not null unique default gen_random_uuid(),
  claimed_at timestamptz,
  result public.check_result,
  reasons public.check_reason[] not null default '{}',
  -- Text rather than a list, so the model can be changed by a setting alone.
  model text check (model ~ '^[a-z0-9.-]{1,60}$'),
  duration_ms integer check (duration_ms >= 0),
  primary key (tray_id, attempt),
  constraint privacy_checks_reasons check ((result is not distinct from 'unsafe') = (cardinality(reasons) > 0))
);
create unique index privacy_checks_one_pending on public.privacy_checks (tray_id) where result is null;
comment on table public.privacy_checks is 'Privacy check attempts. Service-only; no client access.';
alter table public.privacy_checks enable row level security;
revoke all on table public.privacy_checks from public, anon, authenticated;

create function private.check_deadline(p_started_at timestamptz, p_cutoff timestamptz)
returns timestamptz
language sql
immutable
set search_path = ''
as $$
  select least(p_started_at + interval '15 seconds', p_cutoff);
$$;
revoke all on function private.check_deadline(timestamptz, timestamptz) from public;

-- When attempt number p_attempt is due (docs/data-model.md, retry schedule). Null after the ninth.
create function private.check_due_at(p_saved_at timestamptz, p_attempt integer)
returns timestamptz
language sql
immutable
set search_path = ''
as $$
  select p_saved_at + (array[
    interval '0', interval '1 minute', interval '5 minutes', interval '15 minutes', interval '1 hour',
    interval '3 hours', interval '6 hours', interval '12 hours', interval '23 hours 45 minutes'
  ])[p_attempt];
$$;
revoke all on function private.check_due_at(timestamptz, integer) from public;

-- Starts the next attempt. The caller holds the tray's lock and has decided that one is due.
create function private.start_check(p_tray_id uuid)
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_claim uuid;
  v_url text;
begin
  update public.trays set status = 'checking', next_check_at = null where id = p_tray_id;
  insert into public.privacy_checks (tray_id, attempt)
  select p_tray_id, coalesce(max(c.attempt), 0) + 1 from public.privacy_checks c where c.tray_id = p_tray_id
  returning claim into v_claim;
  select s.project_url into v_url from private.photo_sweeper s;
  -- Without an address, or if the request is lost, the attempt times out and is retried.
  if v_url is null then
    raise warning 'a photo is waiting to be checked, but no function has registered its address';
    return;
  end if;
  -- Sent only when this transaction commits.
  perform net.http_post(
    url := v_url || '/functions/v1/privacy-check',
    body := jsonb_build_object('claim', v_claim),
    timeout_milliseconds := 20000
  );
end;
$$;
revoke all on function private.start_check(uuid) from public;

-- Records a failed attempt. The caller holds the tray's lock.
create function private.fail_check(p_tray public.trays, p_attempt smallint, p_result public.check_result, p_model text, p_duration_ms integer)
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_next timestamptz := private.check_due_at(p_tray.saved_at, p_attempt + 1);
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
revoke all on function private.fail_check(public.trays, smallint, public.check_result, text, integer) from public;

-- For privacy-check. The photo to look at, or null if this claim is unknown, used, late or no
-- longer wanted. The 15 seconds run from here.
create function public.claim_check(p_claim uuid)
returns text
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_tray public.trays%rowtype;
begin
  select t.* into v_tray from public.trays t
  join public.privacy_checks c on c.tray_id = t.id
  where c.claim = p_claim;
  if not found or not private.hold_live_member(v_tray.owner_id) then
    return null;
  end if;
  select * into v_tray from public.trays t where t.id = v_tray.id for update;
  if not found or v_tray.status <> 'checking' or v_tray.check_cutoff_at <= clock_timestamp() then
    return null;
  end if;
  update public.privacy_checks set claimed_at = clock_timestamp(), started_at = clock_timestamp()
  where claim = p_claim and claimed_at is null and result is null;
  if not found then
    return null;
  end if;
  return private.tray_path(v_tray.owner_id, v_tray.id);
end;
$$;
revoke all on function public.claim_check(uuid) from public, anon, authenticated;
grant execute on function public.claim_check(uuid) to service_role;

-- For privacy-check. Returns what was recorded: safe, unsafe, error or timeout, or null if the
-- result no longer applies. After unsafe the photo must be removed. Anything that isn't a clear
-- safe or unsafe is an error.
create function public.finish_check(p_claim uuid, p_result text, p_reasons text[], p_model text, p_duration_ms integer)
returns text
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_check public.privacy_checks%rowtype;
  v_tray public.trays%rowtype;
  v_reasons public.check_reason[] := '{}';
  v_result public.check_result := 'error';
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
  select * into v_check from public.privacy_checks c where c.claim = p_claim for update;
  if not found or v_check.claimed_at is null or v_check.result is not null then
    return null;
  end if;

  if clock_timestamp() >= private.check_deadline(v_check.started_at, v_tray.check_cutoff_at) then
    v_result := 'timeout';
  elsif p_result = 'safe' and coalesce(cardinality(p_reasons), 0) = 0 then
    v_result := 'safe';
  elsif p_result = 'unsafe' and cardinality(p_reasons) > 0
        and p_reasons <@ enum_range(null::public.check_reason)::text[] then
    v_result := 'unsafe';
    v_reasons := p_reasons::public.check_reason[];
  end if;

  if v_result in ('error', 'timeout') then
    perform private.fail_check(v_tray, v_check.attempt, v_result, p_model, p_duration_ms);
    return v_result::text;
  end if;
  update public.privacy_checks
  set result = v_result, reasons = v_reasons, model = p_model, duration_ms = p_duration_ms
  where claim = p_claim;
  update public.trays
  set status = case v_result when 'safe' then 'private'::public.tray_status else 'blocked'::public.tray_status end
  where id = v_tray.id;
  return v_result::text;
end;
$$;
revoke all on function public.finish_check(uuid, text, text[], text, integer) from public, anon, authenticated;
grant execute on function public.finish_check(uuid, text, text[], text, integer) to service_role;

-- Every minute: gives up on attempts past their deadline, then starts those that are due.
create function private.run_privacy_checks()
returns integer
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_tray public.trays%rowtype;
  v_attempt smallint;
  v_started integer := 0;
begin
  for v_tray in
    select t.* from public.trays t
    where t.status = 'checking' and exists (
      select 1 from public.privacy_checks c
      where c.tray_id = t.id and c.result is null
        and private.check_deadline(c.started_at, t.check_cutoff_at) <= clock_timestamp()
    )
    for update of t skip locked
  loop
    select c.attempt into v_attempt from public.privacy_checks c where c.tray_id = v_tray.id and c.result is null;
    perform private.fail_check(v_tray, v_attempt, 'timeout', null, null);
  end loop;

  for v_tray in
    select t.* from public.trays t
    where t.status = 'check_failed' and t.next_check_at <= clock_timestamp()
      and t.check_cutoff_at > clock_timestamp() and t.photo_purged_at is null
      and not private.is_deleting(t.owner_id)
    order by t.next_check_at
    limit 20
    for update of t skip locked
  loop
    perform private.start_check(v_tray.id);
    v_started := v_started + 1;
  end loop;
  return v_started;
end;
$$;
revoke all on function private.run_privacy_checks() from public;
select cron.schedule('run-privacy-checks', '* * * * *', 'select private.run_privacy_checks();');

-- The log event ---------------------------------------------------------------------------------

create type public.tray_intent as enum ('private', 'share');
alter table public.analytics_delivery
  add column tray_id uuid references public.trays (id) on delete set null,
  add column log_id uuid,
  add column intent public.tray_intent;
alter table public.analytics_delivery drop constraint analytics_delivery_slice01_events;
-- tray_id is not required of a log: it becomes null when the tray is deleted.
alter table public.analytics_delivery add constraint analytics_delivery_fields check (
  (event = 'sign_up' and tray_id is null and log_id is null and intent is null)
  or (event = 'log' and log_id is not null and intent is not null)
);
create unique index analytics_delivery_one_log on public.analytics_delivery (tray_id) where event = 'log';
create unique index analytics_delivery_log_id on public.analytics_delivery (log_id) where event = 'log';

create function public.is_known_client(p_app_version text, p_platform text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(p_app_version = any (enum_range(null::public.app_build)::text[]), false)
    and coalesce(p_platform = any (enum_range(null::public.client_platform)::text[]), false);
$$;
revoke all on function public.is_known_client(text, text) from public, anon, authenticated;
grant execute on function public.is_known_client(text, text) to service_role;

-- As before, and in the same transaction queues the log event and starts the first check. A
-- repeated save never gets here twice, so there is one event per tray.
drop function public.finish_tray(uuid, uuid);
create function public.finish_tray(p_user_id uuid, p_tray_id uuid, p_app_version text, p_platform text)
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
  insert into public.analytics_delivery (actor_id, event, app_version, platform, tray_id, log_id, intent)
  values (p_user_id, 'log', p_app_version::public.app_build, p_platform::public.client_platform,
          p_tray_id, gen_random_uuid(), 'private');
  perform private.start_check(p_tray_id);
  return true;
end;
$$;
revoke all on function public.finish_tray(uuid, uuid, text, text) from public, anon, authenticated;
grant execute on function public.finish_tray(uuid, uuid, text, text) to service_role;

-- Keeping and deleting photos -------------------------------------------------------------------

-- The one rule for whether a saved tray's photo may still be kept and shown to its owner.
create function private.photo_may_stay(p_tray public.trays, p_at timestamptz)
returns boolean
language sql
stable
set search_path = ''
as $$
  select p_tray.photo_purged_at is null and (
    p_tray.status = 'private'
    or (p_tray.status in ('checking', 'check_failed') and p_tray.check_cutoff_at > p_at)
  );
$$;
revoke all on function private.photo_may_stay(public.trays, timestamptz) from public;

create or replace function public.viewable_photos(p_user_id uuid, p_tray_ids uuid[])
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
    and private.photo_may_stay(t, now() + interval '60 seconds')
    and exists (select 1 from public.profiles p where p.id = p_user_id)
    and not private.is_deleting(p_user_id);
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
          or (private.photo_may_stay(t, now()) and not private.is_deleting(t.owner_id))
        )
    )
  order by o.created_at
  limit least(greatest(p_limit, 0), 100);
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
  set status = 'check_failed', next_check_at = null, photo_purged_at = now(), purge_reason = 'check_expired'
  where t.id in (
    select e.id from public.trays e
    where e.status in ('checking', 'check_failed') and e.photo_purged_at is null and e.check_cutoff_at <= now()
      and not private.photo_exists(private.tray_path(e.owner_id, e.id))
    for update skip locked
  );
  update public.trays t
  set photo_purged_at = now(), purge_reason = 'unsafe'
  where t.id in (
    select b.id from public.trays b
    where b.status = 'blocked' and b.photo_purged_at is null
      and not private.photo_exists(private.tray_path(b.owner_id, b.id))
    for update skip locked
  );
end;
$$;

-- The one-time notice ---------------------------------------------------------------------------

-- The caller has read that these photos were deleted. Works once per tray, on their own trays.
create function public.mark_notices_seen(p_tray_ids uuid[])
returns void
language sql
volatile
security definer
set search_path = ''
as $$
  update public.trays t set owner_notice_seen_at = now()
  where t.owner_id = (select auth.uid()) and t.id = any (p_tray_ids)
    and t.photo_purged_at is not null and t.owner_notice_seen_at is null and t.status <> 'deleting'
    and exists (select 1 from public.profiles p where p.id = (select auth.uid()))
    and not private.is_deleting((select auth.uid()));
$$;
revoke all on function public.mark_notices_seen(uuid[]) from public, anon, authenticated;
grant execute on function public.mark_notices_seen(uuid[]) to authenticated;

-- Trays saved before this migration ----------------------------------------------------------------

-- Photos still inside their 24 hours get a first check from the job. The cutoff doesn't move. No
-- log event is added: the build they came from isn't known, and no real member has joined yet.
update public.trays set status = 'check_failed', next_check_at = now()
where status = 'checking' and photo_purged_at is null and check_cutoff_at > now();
