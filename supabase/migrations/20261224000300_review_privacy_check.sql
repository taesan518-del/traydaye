-- Slice 02b, Codex review 1, findings 2, 3, 5 and 6. Applied migrations are not edited (rule 8).
--
-- Finding 2: a photo is removed only after its tray has been given up under the tray's lock. A safe
-- result needs a tray that is still `checking`, so from then on the photo can't pass. Before, the
-- sweep could list a photo whose safe result was recorded but not yet committed.

-- Gives up on every unchecked tray at its cutoff, along with any attempt still pending (finding 6).
-- A tray that is locked is being decided right now, and is left for the next run.
create function private.expire_checks()
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_ids uuid[];
begin
  with due as (
    select t.id from public.trays t
    where t.check_cutoff_at <= now() and t.photo_purged_at is null
      and (t.status = 'checking' or (t.status = 'check_failed' and t.next_check_at is not null))
    for update skip locked
  ), given_up as (
    update public.trays t set status = 'check_failed', next_check_at = null
    from due where t.id = due.id
    returning t.id
  )
  select array_agg(g.id) into v_ids from given_up g;
  update public.privacy_checks set result = 'timeout' where tray_id = any (v_ids) and result is null;
end;
$$;
revoke all on function private.expire_checks() from public;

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
  perform private.expire_checks();
  return query
  select o.name
  from storage.objects o
  where o.bucket_id = 'tray-photos'
    and not exists (
      select 1 from public.trays t
      where private.tray_path(t.owner_id, t.id) = o.name
        and (
          t.status = 'uploading'
          or (
            not private.is_deleting(t.owner_id)
            -- `checking` at any age: it may be passing right now. expire_checks ends that state.
            and (t.status in ('checking', 'private') or (t.status = 'check_failed' and t.check_cutoff_at > now()))
          )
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

-- Finding 3: a link lasts 60 seconds from when Storage signs it, which is after this check. An
-- unchecked photo therefore gets no link in its last two minutes, and photo-urls gives up if
-- signing takes longer than 30 seconds. No link outlasts the cutoff.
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
    and private.photo_may_stay(t, now() + interval '2 minutes')
    and exists (select 1 from public.profiles p where p.id = p_user_id)
    and not private.is_deleting(p_user_id);
$$;

-- Finding 5: the deadline is read again under the tray's lock, because the attempt may have been
-- claimed, which restarts its 15 seconds, while this was getting there.
create or replace function private.run_privacy_checks()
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
  perform private.expire_checks();

  for v_tray in
    select t.* from public.trays t
    where t.status = 'checking' and exists (
      select 1 from public.privacy_checks c
      where c.tray_id = t.id and c.result is null
        and private.check_deadline(c.started_at, t.check_cutoff_at) <= clock_timestamp()
    )
    for update of t skip locked
  loop
    select c.attempt into v_attempt from public.privacy_checks c
    where c.tray_id = v_tray.id and c.result is null
      and private.check_deadline(c.started_at, v_tray.check_cutoff_at) <= clock_timestamp();
    if found then
      perform private.fail_check(v_tray, v_attempt, 'timeout', null, null);
    end if;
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
