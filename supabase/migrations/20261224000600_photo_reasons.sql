-- Slice 02b, after San's iPhone test on 24 Dec 2026.
--
-- 1. The owner can see why a photo was deleted. They still can't read privacy_checks, so
--    finish_check copies the coded reasons onto the tray. Never any text from the model.
alter table public.trays add column blocked_for public.check_reason[] not null default '{}';
update public.trays t set blocked_for = c.reasons
from public.privacy_checks c
where c.tray_id = t.id and c.result = 'unsafe' and t.status = 'blocked';
grant select (blocked_for) on public.trays to authenticated;

create or replace function public.finish_check(p_claim uuid, p_result text, p_reasons text[], p_model text, p_duration_ms integer)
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
  set status = case v_result when 'safe' then 'private'::public.tray_status else 'blocked'::public.tray_status end,
      blocked_for = v_reasons
  where id = v_tray.id;
  return v_result::text;
end;
$$;

-- 2. A day in the calendar shows its latest photo that is still there. Only if none is left is
--    `latest` a tray without one, which the app draws as a grey square. The count is unchanged.
create or replace function public.my_log(p_month date)
returns jsonb
language sql
stable
security invoker
set search_path = ''
as $$
  with mine as (
    select t.id, t.procedure_category as category, t.tray_date as day, t.saved_at,
      t.photo_purged_at is null
        and (t.status = 'private' or (t.status in ('checking', 'check_failed') and t.check_cutoff_at > now())) as has_photo
    from public.trays t
  ),
  days as (
    select m.day, count(*)::int as trays, (array_agg(m.id order by m.has_photo desc, m.saved_at desc, m.id desc))[1] as latest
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
