-- LOCAL DEVELOPMENT ONLY. Supabase applies this file on `supabase start` and `supabase db reset`
-- for the local stack. It is not a migration and must never be run against the hosted project.
--
-- 200 single-use invites for the Maestro flows in e2e/, codes E2ETEST222 to E2ETEST2..., all for
-- the display name "Tester". `supabase db reset` restores any that the flows have used.
insert into public.cohort_invites (code, display_name, expires_at)
select
  'E2ETEST'
    || substr(x.a, (n / 961) % 31 + 1, 1)
    || substr(x.a, (n / 31) % 31 + 1, 1)
    || substr(x.a, n % 31 + 1, 1),
  'Tester',
  now() + interval '365 days'
from generate_series(0, 199) as n,
  (select '23456789ABCDEFGHJKMNPQRSTUVWXYZ'::text as a) as x
on conflict do nothing;
