-- Isghaa (إصغاء) — optional accounts, family, and progress sync.
-- Migration 1/3: private schema, pure helpers, core tables.
--
-- Design constraints (see supabase/README.md):
-- * Accounts are OPTIONAL. Guest/local use stays complete; nothing in
--   this schema is required to use the app.
-- * No email/phone copies here: identity stays in auth.users, this
--   schema stores only the minimum needed for family + sync.
-- * Every user-owned row is reachable by ON DELETE CASCADE from
--   auth.users (full account deletion), except the two documented
--   ON DELETE SET NULL audit/creator links, which must not destroy a
--   shared family when one guardian deletes their account.
-- * Range checks mirror the Flutter validators (family.dart,
--   local_store.dart): 6236 ayahs total, points cap, name lengths.
--
-- Nothing here has been applied to the live project by the authors of
-- this file; apply manually per supabase/README.md.

create schema if not exists private;
revoke all on schema private from public;
revoke all on schema private from anon;
grant usage on schema private to authenticated;
grant usage on schema private to service_role;

-- Ayah counts per surah (Hafs numbering, total 6236), identical to
-- AyahPosition.ayahCounts in app/lib/local_store.dart. Pure math, so
-- it is safe to expose to authenticated for CHECK evaluation.
create or replace function private.is_valid_ayah(p_surah int, p_ayah int)
returns boolean
language sql
immutable
set search_path = ''
as $$
  select p_surah between 1 and 114
     and p_ayah >= 1
     and p_ayah <= (array[
       7,286,200,176,120,165,206,75,129,109,123,111,43,52,99,128,111,
       110,98,135,112,78,118,64,77,227,93,88,69,60,34,30,73,54,45,83,
       182,88,75,85,54,53,89,59,37,35,38,29,18,45,60,49,62,55,78,96,
       29,22,24,13,14,11,11,18,12,12,30,52,52,44,28,28,20,56,40,31,
       50,40,46,42,29,19,36,25,22,17,19,26,30,20,15,21,11,8,8,19,5,
       8,8,11,11,8,3,9,5,4,7,3,6,3,5,4,5,6
     ])[p_surah];
$$;
revoke all on function private.is_valid_ayah(int, int) from public;
revoke all on function private.is_valid_ayah(int, int) from anon;
grant execute on function private.is_valid_ayah(int, int) to authenticated;
grant execute on function private.is_valid_ayah(int, int) to service_role;

create or replace function private.set_updated_at()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  new.updated_at := now();
  return new;
end;
$$;
revoke all on function private.set_updated_at() from public;
revoke all on function private.set_updated_at() from anon;
grant execute on function private.set_updated_at() to authenticated;
grant execute on function private.set_updated_at() to service_role;

-- One row per auth user. Created by trigger on signup (migration 3);
-- direct insert of one's own row is also allowed by policy as a
-- self-healing path. No direct delete policy: account deletion goes
-- through public.delete_my_account() so auth.users is removed too.
create table public.profiles (
  id uuid primary key references auth.users (id) on delete cascade,
  display_name text not null
    check (char_length(btrim(display_name)) between 1 and 40),
  locale text not null default 'ar' check (locale in ('ar', 'en')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- A family is created only via public.create_family() (migration 3),
-- which atomically adds the creator as guardian. created_by is
-- SET NULL (not CASCADE) so a creator deleting their account does not
-- destroy the family for the remaining guardians/children; the
-- last-guardian trigger (migration 3) removes a family that would be
-- left with no guardian at all.
create table public.families (
  id uuid primary key default gen_random_uuid(),
  name text not null check (char_length(btrim(name)) between 1 and 60),
  created_by uuid references public.profiles (id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index families_created_by_idx on public.families (created_by);

-- A member is either guardian-managed (profile_id null: typically a
-- young child with no account, data entered by the guardian) or
-- linked to an account (profile_id set, only via invite acceptance —
-- never by a guardian typing someone else's id; see migration 2/3).
-- A guardian must always be an account holder.
-- age_years is optional and may be omitted entirely (data
-- minimization); no birthdate is stored.
create table public.family_members (
  id uuid primary key default gen_random_uuid(),
  family_id uuid not null
    references public.families (id) on delete cascade,
  profile_id uuid references public.profiles (id) on delete cascade,
  role text not null check (role in ('guardian', 'child')),
  display_name text not null
    check (char_length(btrim(display_name)) between 1 and 40),
  age_years int check (age_years between 1 and 120),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (role = 'child' or profile_id is not null)
);
create index family_members_family_idx
  on public.family_members (family_id);
create index family_members_profile_idx
  on public.family_members (profile_id);
-- One account, at most one seat per family.
create unique index family_members_one_seat_per_profile
  on public.family_members (family_id, profile_id)
  where profile_id is not null;

-- Guardian-visible progress summary per member. Mirrors
-- MemberProgress in app/lib/family.dart exactly, including caps.
-- Points and the wird target are guardian-controlled (trigger in
-- migration 3); a linked child may update their own memorized/wird
-- done counts but cannot inflate points.
-- updated_by is SET NULL so deleting the editor's account does not
-- delete the child's progress; the link itself is erased.
create table public.member_progress (
  member_id uuid primary key
    references public.family_members (id) on delete cascade,
  memorized_ayahs int not null default 0
    check (memorized_ayahs between 0 and 6236),
  wird_target_ayahs int not null default 0
    check (wird_target_ayahs between 0 and 6236),
  wird_done_ayahs int not null default 0
    check (wird_done_ayahs between 0 and 6236),
  points int not null default 0 check (points between 0 and 10000000),
  updated_by uuid references public.profiles (id) on delete set null,
  client_updated_at timestamptz,
  updated_at timestamptz not null default now()
);

-- The account holder's own detailed progress (memorized set +
-- bookmarks from LocalState). Owner-only: even a guardian cannot read
-- a linked child's ayah_marks; guardians see only member_progress.
create table public.ayah_marks (
  owner_id uuid not null
    references public.profiles (id) on delete cascade,
  surah int not null check (surah between 1 and 114),
  ayah int not null check (ayah >= 1),
  kind text not null check (kind in ('memorized', 'bookmark')),
  client_updated_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (owner_id, surah, ayah, kind),
  check (private.is_valid_ayah(surah, ayah))
);

-- Last reading position (LocalState.lastPosition), owner-only.
create table public.reading_state (
  owner_id uuid primary key
    references public.profiles (id) on delete cascade,
  last_surah int check (last_surah between 1 and 114),
  last_ayah int check (last_ayah >= 1),
  client_updated_at timestamptz,
  updated_at timestamptz not null default now(),
  -- Both null or both set and valid. Written so a half-null pair
  -- fails outright instead of slipping through a NULL check result.
  check (
    (last_surah is null) = (last_ayah is null)
    and (
      last_surah is null
      or private.is_valid_ayah(last_surah, last_ayah)
    )
  )
);

-- Offline-delete propagation for the owner's own marks: when a device
-- deletes a mark offline it pushes a tombstone so other devices drop
-- it instead of resurrecting it on the next upsert. entity_key is
-- 'surah:ayah:kind'. Retention/cleanup is an operational task (see
-- README); rows die with the account via CASCADE.
create table public.sync_tombstones (
  owner_id uuid not null
    references public.profiles (id) on delete cascade,
  entity text not null check (entity in ('ayah_mark')),
  entity_key text not null
    check (char_length(entity_key) between 3 and 32),
  deleted_at timestamptz not null default now(),
  primary key (owner_id, entity, entity_key)
);

-- Invite codes link an account into a family with consent: the
-- guardian's app generates a high-entropy code, only its SHA-256 hash
-- is stored, and the invited account redeems it via
-- public.accept_family_invite(). Short expiry and small use caps are
-- enforced by CHECK, not just by the client.
create table public.family_invites (
  id uuid primary key default gen_random_uuid(),
  family_id uuid not null
    references public.families (id) on delete cascade,
  code_hash text not null unique
    check (code_hash ~ '^[0-9a-f]{64}$'),
  role text not null default 'child'
    check (role in ('guardian', 'child')),
  created_by uuid not null
    references public.profiles (id) on delete cascade,
  max_uses int not null default 1 check (max_uses between 1 and 10),
  uses int not null default 0 check (uses between 0 and max_uses),
  expires_at timestamptz not null,
  created_at timestamptz not null default now(),
  check (expires_at > created_at),
  check (expires_at <= created_at + interval '7 days')
);
create index family_invites_family_idx
  on public.family_invites (family_id);
