-- Slice 01: analytics outbox, sign_up only.
-- See docs/data-model.md (analytics_delivery) and docs/analytics-events.md.
-- Later slices add the tray and event-specific columns and widen the event check.
-- No emitter exists yet: rows are queued here and nothing is sent to PostHog.

create type public.analytics_event as enum (
  'sign_up', 'log', 'share', 'wave', 'bite', 'hall_visit', 'invite'
);

-- Shipped builds. Each release adds its version with a new migration.
create type public.app_build as enum ('1.0.0');

create type public.client_platform as enum ('ios', 'android');

create table public.analytics_delivery (
  -- Sent as $insert_id.
  event_id uuid primary key default gen_random_uuid(),
  actor_id uuid not null references auth.users (id) on delete cascade,
  event public.analytics_event not null,
  occurred_at timestamptz not null default now(),
  app_version public.app_build not null,
  platform public.client_platform not null,
  delivered_at timestamptz,
  constraint analytics_delivery_slice01_events check (event = 'sign_up')
);

-- One sign_up per actor.
create unique index analytics_delivery_one_sign_up
  on public.analytics_delivery (actor_id)
  where event = 'sign_up';

comment on table public.analytics_delivery is
  'Server outbox for PostHog events. Service-only; no client access.';

alter table public.analytics_delivery enable row level security;
-- No policies: anon and authenticated are denied everything.
revoke all on table public.analytics_delivery from public, anon, authenticated;
