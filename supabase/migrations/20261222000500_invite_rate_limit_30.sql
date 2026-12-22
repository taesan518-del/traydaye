-- Slice 01: raise the invite rate limit from 5 to 30 failed guesses per client per 15 minutes
-- (San, 22 Dec 2026). Many pilot members may join on the same Wi-Fi, which is one IP address,
-- so 5 mistyped codes could hold up the whole group.
--
-- Why 30 is still safe: a code is 10 symbols from a 31-symbol alphabet, 31^10 ≈ 8.2 × 10^14
-- possible codes (about 49.5 bits), drawn with a cryptographic random source. At 30 guesses per
-- 15 minutes one address gets 2,880 guesses a day. With 100 live invites, the chance that one
-- address finds any of them in 60 days is about 2 × 10^-8; even 10,000 addresses together
-- would have about 2 × 10^-4.
--
-- Only the limit changes. Everything else is as in 20261222000400.
create or replace function public.check_invite(p_client_key text, p_code text)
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

  if (select count(*) from private.invite_failures where client_key = p_client_key) >= 30 then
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
