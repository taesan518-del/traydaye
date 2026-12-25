-- Slice 02b, Codex review 2, findings 3 to 5. Applied migrations are not edited (rule 8).

-- Finding 3: attempts left open when an earlier version gave up on their tray.
update public.privacy_checks c set result = 'timeout'
from public.trays t
where t.id = c.tray_id and c.result is null and t.status <> 'checking';

-- Finding 4: a retry holds the owner's account first, like every other step, so none starts once
-- the account is frozen. Finding 5: each tray is chosen first, then locked and looked at again.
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
    perform 1 from public.trays t
    where t.id = v_id and t.status = 'check_failed' and t.next_check_at <= clock_timestamp()
      and t.check_cutoff_at > clock_timestamp() and t.photo_purged_at is null
    for update;
    continue when not found;
    perform private.start_check(v_id);
    v_started := v_started + 1;
  end loop;
  return v_started;
end;
$$;
