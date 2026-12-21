-- Slice 01: rate limit on invite checks (San, 22 Dec 2026).
-- A client gets 5 failed guesses per 15 minutes. A failed guess is a code that was never issued.
-- Used and expired codes are refused the same way but don't count, because they aren't guesses.
-- While a client is limited, every code is refused, valid or not, and no name is returned.
--
-- client_key is a keyed hash of the caller's IP address made by redeem-invite. The raw IP is
-- never stored, and rows are deleted after 15 minutes.

create table private.invite_failures (
  client_key text not null,
  failed_at timestamptz not null default now()
);

create index invite_failures_client_time on private.invite_failures (client_key, failed_at);

alter table private.invite_failures enable row level security;
revoke all on table private.invite_failures from public, anon, authenticated;

-- Returns {"status": valid, "display_name": ...} | {"status": invalid_invite} | {"status": rate_limited}.
create function public.check_invite(p_client_key text, p_code text)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_code text := private.normalize_code(p_code);
  v_name text;
begin
  if p_client_key is null or p_client_key = '' then
    raise exception 'client key required';
  end if;

  -- Serialize checks from one client so a burst can't slip past the count.
  perform pg_advisory_xact_lock(hashtextextended('check_invite:' || p_client_key, 0));

  delete from private.invite_failures
  where client_key = p_client_key and failed_at <= now() - interval '15 minutes';

  if (select count(*) from private.invite_failures where client_key = p_client_key) >= 5 then
    return jsonb_build_object('status', 'rate_limited');
  end if;

  v_name := public.preview_invite(v_code);
  if v_name is not null then
    return jsonb_build_object('status', 'valid', 'display_name', v_name);
  end if;

  if not exists (select 1 from public.cohort_invites i where i.code = v_code) then
    insert into private.invite_failures (client_key) values (p_client_key);
  end if;
  return jsonb_build_object('status', 'invalid_invite');
end;
$$;
revoke all on function public.check_invite(text, text) from public, anon, authenticated;
grant execute on function public.check_invite(text, text) to service_role;

create function private.purge_invite_failures()
returns integer
language sql
volatile
security definer
set search_path = ''
as $$
  with gone as (
    delete from private.invite_failures where failed_at <= now() - interval '15 minutes' returning 1
  )
  select count(*)::int from gone;
$$;
revoke all on function private.purge_invite_failures() from public;

select cron.schedule(
  'purge-invite-failures',
  '*/15 * * * *',
  'select private.purge_invite_failures();'
);
