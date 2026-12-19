-- Isghaa (إصغاء) — plan + safe-statistics sync extension.
-- Migration 4: owner-only hifz plan state and daily aggregated
-- activity statistics, for the optional account sync client
-- (app/lib/plan_stats_sync.dart + progress_sync.dart).
--
-- Design constraints:
-- * Accounts stay OPTIONAL; guest/local use is complete without
--   these tables. The client treats their absence (this migration
--   not yet applied) as a declared partial sync: marks/position
--   still sync, plan/statistics are reported not enabled yet.
-- * The plan JSON is the client's sanitized snapshot: AI tasmee
--   signals (with analysis job ids) and the adaptive-adjustment
--   source are stripped client-side before upload and must never
--   be stored here. The CHECK below rejects a plan object that
--   carries an aiSignals key, as a server-side backstop.
-- * Statistics are daily aggregates only (date, kind, counts).
--   No error notes, no per-ayah mistakes, no sessions, no audio:
--   those stay on the device by design.
-- * Every row is owner-only (RLS, no anon policy) and dies with
--   the account via ON DELETE CASCADE from profiles.
--
-- NOT applied to the live project by the authors of this file;
-- apply manually per supabase/README.md, then run the real-user
-- RLS test before enabling accounts for users.

-- The account holder's own memorization plan (settings, chunks,
-- completion events, adaptive state, rest days) as one JSON
-- document, mirroring the client's canonical snapshot. One row
-- per owner; deletion of the row propagates a plan deletion.
create table public.hifz_plan_state (
  owner_id uuid primary key
    references public.profiles (id) on delete cascade,
  plan jsonb not null
    check (jsonb_typeof(plan) = 'object')
    check (plan ->> 'v' = '1')
    check (not (plan ? 'aiSignals'))
    check (octet_length(plan::text) <= 4194304),
  client_updated_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- Daily aggregated activity statistics, owner-only. Caps mirror
-- the Flutter validators (plan_stats_sync.dart / stats.dart).
create table public.stats_daily (
  owner_id uuid not null
    references public.profiles (id) on delete cascade,
  day date not null
    check (day >= date '2020-01-01'),
  kind text not null
    check (kind in ('memorized', 'wird', 'review', 'session')),
  ayahs int not null default 0
    check (ayahs between 0 and 100000),
  event_count int not null default 0
    check (event_count between 0 and 10000),
  minutes int not null default 0
    check (minutes between 0 and 100000),
  client_updated_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (owner_id, day, kind),
  check (ayahs + event_count + minutes > 0)
);
create index stats_daily_owner_day_idx
  on public.stats_daily (owner_id, day);

-- updated_at maintenance, same trigger function as migration 1.
create trigger hifz_plan_state_set_updated_at
  before update on public.hifz_plan_state
  for each row execute function private.set_updated_at();
create trigger stats_daily_set_updated_at
  before update on public.stats_daily
  for each row execute function private.set_updated_at();

-- RLS: owner-only, no anon access, least-privilege grants.
alter table public.hifz_plan_state enable row level security;
alter table public.stats_daily enable row level security;

revoke all on public.hifz_plan_state from public, anon, authenticated;
revoke all on public.stats_daily from public, anon, authenticated;

grant select, insert, update, delete on public.hifz_plan_state
  to authenticated;
grant select, insert, update, delete on public.stats_daily
  to authenticated;

create policy hifz_plan_state_all_own on public.hifz_plan_state
  for all to authenticated
  using (owner_id = (select auth.uid()))
  with check (owner_id = (select auth.uid()));

create policy stats_daily_all_own on public.stats_daily
  for all to authenticated
  using (owner_id = (select auth.uid()))
  with check (owner_id = (select auth.uid()));
