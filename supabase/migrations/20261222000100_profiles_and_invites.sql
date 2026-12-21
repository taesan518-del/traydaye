-- Slice 01: cohort invites and member profiles.
-- See docs/data-model.md (profiles, cohort_invites) and docs/privacy-rules.md.
--
-- Codes use an unambiguous alphabet: digits 2-9 and A-Z without I, L and O (31 symbols).
-- Invite codes are 10 symbols (about 8 x 10^14 combinations), friend codes 8.

create schema if not exists private;
revoke all on schema private from public;

-- Random code from the 31-symbol alphabet, using rejection sampling so every symbol is equally likely.
create function private.random_code(p_length integer)
returns text
language plpgsql
volatile
set search_path = ''
as $$
declare
  v_alphabet constant text := '23456789ABCDEFGHJKMNPQRSTUVWXYZ';
  v_code text := '';
  v_byte integer;
begin
  while char_length(v_code) < p_length loop
    v_byte := get_byte(extensions.gen_random_bytes(1), 0);
    -- 248 = 8 * 31; bytes at or above it would bias the first symbols.
    if v_byte < 248 then
      v_code := v_code || substr(v_alphabet, (v_byte % 31) + 1, 1);
    end if;
  end loop;
  return v_code;
end;
$$;
revoke all on function private.random_code(integer) from public;

-- cohort_invites -------------------------------------------------------------

create table public.cohort_invites (
  code text primary key
    constraint cohort_invites_code_format check (code ~ '^[2-9A-HJKMNP-Z]{10}$'),
  display_name text not null
    constraint cohort_invites_display_name_letters check (display_name ~ '^[[:alpha:]]{1,30}$'),
  expires_at timestamptz not null,
  -- A used invite is deleted along with its account.
  used_by uuid unique references auth.users (id) on delete cascade,
  used_at timestamptz,
  constraint cohort_invites_used_together check ((used_by is null) = (used_at is null))
);

comment on table public.cohort_invites is
  'Single-use invite secrets issued by San. No client access; read and consumed only by the redemption service.';

alter table public.cohort_invites enable row level security;
-- No policies: anon and authenticated are denied everything. San uses the dashboard.
revoke all on table public.cohort_invites from public, anon, authenticated;

-- For San, in the dashboard SQL editor:
--   select private.issue_invite('Alex', now() + interval '30 days');
create function private.issue_invite(p_display_name text, p_expires_at timestamptz)
returns text
language plpgsql
volatile
set search_path = ''
as $$
declare
  v_code text;
begin
  loop
    v_code := private.random_code(10);
    begin
      insert into public.cohort_invites (code, display_name, expires_at)
      values (v_code, p_display_name, p_expires_at);
      return v_code;
    exception when unique_violation then
      -- Codes are never reissued; try another.
    end;
  end loop;
end;
$$;
revoke all on function private.issue_invite(text, timestamptz) from public;

-- profiles -------------------------------------------------------------------

create table public.profiles (
  id uuid primary key references auth.users (id) on delete cascade,
  -- Copied from the invite at redemption. Clients cannot change it.
  display_name text not null
    constraint profiles_display_name_letters check (display_name ~ '^[[:alpha:]]{1,30}$'),
  -- Readable by its owner only.
  friend_code text not null unique
    constraint profiles_friend_code_format check (friend_code ~ '^[2-9A-HJKMNP-Z]{8}$'),
  -- Until the wardrobe slice adds outfit_items, the only valid outfit is the empty map,
  -- so unknown items can't be stored. That slice replaces this constraint.
  outfit jsonb not null default '{}'::jsonb
    constraint profiles_outfit_empty_until_wardrobe check (outfit = '{}'::jsonb),
  -- Set by the deletion service.
  deleting_at timestamptz
);

comment on table public.profiles is
  'One row per live pilot member. Created only by redemption; removed only by the account cascade.';

alter table public.profiles enable row level security;

revoke all on table public.profiles from public, anon, authenticated;
-- Self reads in full. Friends' projection arrives with friendships.
grant select on table public.profiles to authenticated;
-- Self may change outfit only. Everything else is service-only.
grant update (outfit) on table public.profiles to authenticated;

create policy profiles_select_self
  on public.profiles
  for select
  to authenticated
  using (id = (select auth.uid()) and deleting_at is null);

create policy profiles_update_self
  on public.profiles
  for update
  to authenticated
  using (id = (select auth.uid()) and deleting_at is null)
  with check (id = (select auth.uid()) and deleting_at is null);
