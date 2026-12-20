-- Isghaa (إصغاء) — Migration 5: explicit consent before a child's
-- progress summary is shared with the family on the server.
--
-- Why this migration exists: migrations 1-3 let a guardian create a
-- family, add a guardian-managed child seat, and write that child's
-- member_progress row with no recorded consent step, and let a linked
-- child seat's summary be written as soon as the seat exists. Joining
-- a family (invite acceptance) is not consent to share progress.
-- This migration makes sharing fail-closed:
--
-- * One consent row per child seat (family_progress_consents),
--   written only through the three RPCs below; no direct
--   INSERT/UPDATE/DELETE grant, so consent cannot be forged or
--   quietly edited through PostgREST table writes.
-- * Guardian-managed child (no account): a family guardian grants.
--   The seat must not state an adult age: an adult's progress may
--   not be shared on a guardian's say-so; they join by invite and
--   consent for themselves.
-- * Linked child account: only the seat holder grants. A guardian
--   (the recipient of the summary) can never grant on their behalf.
--   When the seat states an age under 18, sharing additionally
--   needs a guardian confirmation recorded after the seat holder's
--   grant (child assent + guardian consent, two distinct people:
--   one seat per profile per family makes them structurally
--   distinct, and a CHECK restates it).
-- * member_progress INSERT/UPDATE for a child seat is rejected by
--   trigger unless an active consent exists at write time. The
--   client mirrors this for UX, but the server is the enforcement.
-- * Revocation is deliberately easier than granting: the seat
--   holder or any family guardian may revoke, and deleting the
--   consent row purges the shared summary in the same transaction
--   (trigger), whichever path deletes it (revoke RPC, seat/family/
--   account cascade). There is no state where a summary outlives
--   its consent — including summaries written before this
--   migration existed, which the final statement below purges
--   at apply time (no consent row can exist yet, so every child
--   summary at that point is unconsented by definition).
-- * Seat changes that change the consent basis fail closed:
--   demoting a guardian seat to child, unlinking a linked child,
--   or stating an adult age on a guardian-managed child deletes
--   the consent (and therefore the summary); stating an under-18
--   age on a linked child whose consent lacks guardian
--   confirmation deletes the summary until confirmation + re-push.
--
-- Concurrency: grant/confirm/revoke lock the seat row FOR UPDATE;
-- the progress guard locks the seat row FOR SHARE and the consent
-- row FOR SHARE before checking, so a push racing a revocation
-- either lands first (and is then purged by the revocation) or
-- sees no consent and is rejected. A summary cannot slip past a
-- concurrent revoke.
--
-- Honest limits: age_years is optional and self/guardian-stated;
-- nothing here verifies identity, guardianship, or age in the real
-- world. A linked minor who never states an age is treated as able
-- to consent for their own summary (still only a summary: ayah
-- marks, audio, and error notes never leave the device). The
-- consent_version records which consent text was shown; bumping
-- the text does not by itself invalidate older consents — that is
-- a product/legal decision to make explicitly if ever needed.
--
-- NOT applied to the live project by the authors of this file;
-- apply manually per supabase/README.md. Until it is applied, the
-- client detects the missing consent table/RPCs and refuses to
-- share any child progress (declared unavailable, fail-closed),
-- while family/invite management keeps working.

create table public.family_progress_consents (
  member_id uuid primary key
    references public.family_members (id) on delete cascade,
  scope text not null default 'progress_summary'
    check (scope = 'progress_summary'),
  consent_version int not null
    check (consent_version between 1 and 1000),
  granted_by uuid not null
    references public.profiles (id) on delete cascade,
  granted_at timestamptz not null default now(),
  guardian_confirmed_by uuid
    references public.profiles (id) on delete cascade,
  guardian_confirmed_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (
    (guardian_confirmed_by is null)
      = (guardian_confirmed_at is null)
  ),
  check (
    guardian_confirmed_by is null
    or guardian_confirmed_by <> granted_by
  )
);

alter table public.family_progress_consents
  enable row level security;
revoke all on public.family_progress_consents
  from public, anon, authenticated;
-- Read-only for the API roles: every write goes through the RPCs.
grant select on public.family_progress_consents to authenticated;

-- Visible to the family's guardians and the seat holder, exactly
-- like the seat itself; a linked child never sees a sibling's
-- consent state.
create policy family_progress_consents_select
  on public.family_progress_consents
  for select to authenticated
  using (private.can_view_member(member_id));

create trigger family_progress_consents_set_updated_at
  before update on public.family_progress_consents
  for each row execute function private.set_updated_at();

-- Active = consent row exists for a child seat and, for a linked
-- seat stating an under-18 age, guardian confirmation is recorded.
-- A guardian-managed seat stating an adult age is never active
-- (defense in depth behind the grant RPC and seat-change guard).
create or replace function private.has_active_progress_consent(
  p_member_id uuid
)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.family_progress_consents c
    join public.family_members m on m.id = c.member_id
    where c.member_id = p_member_id
      and m.role = 'child'
      and c.scope = 'progress_summary'
      and (
        (m.profile_id is null
          and (m.age_years is null or m.age_years < 18))
        or (m.profile_id is not null
          and (m.age_years is null or m.age_years >= 18
               or c.guardian_confirmed_by is not null))
      )
  );
$$;
revoke all on function private.has_active_progress_consent(uuid)
  from public;
revoke all on function private.has_active_progress_consent(uuid)
  from anon;
grant execute on function private.has_active_progress_consent(uuid)
  to authenticated;
grant execute on function private.has_active_progress_consent(uuid)
  to service_role;

-- Revocation (or any consent deletion) purges the shared summary
-- in the same transaction.
create or replace function private.purge_progress_on_consent_delete()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  delete from public.member_progress p
  where p.member_id = old.member_id;
  return old;
end;
$$;
revoke all on function private.purge_progress_on_consent_delete()
  from public;
revoke all on function private.purge_progress_on_consent_delete()
  from anon;
grant execute on function private.purge_progress_on_consent_delete()
  to authenticated;
grant execute on function private.purge_progress_on_consent_delete()
  to service_role;

create trigger family_progress_consents_purge_progress
  after delete on public.family_progress_consents
  for each row
  execute function private.purge_progress_on_consent_delete();

-- The enforcement point: no child summary without active consent.
-- Locks seat (FOR SHARE) and consent (FOR SHARE) so a concurrent
-- revoke/confirm/seat-change serializes against this write.
-- Trusted server paths (service_role, definer RPCs) run as a
-- different current_user and are exempt, matching
-- guard_member_progress; direct API writes run as 'authenticated'.
create or replace function private.guard_member_progress_consent()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text;
  v_profile_id uuid;
  v_age_years int;
  v_confirmed_by uuid;
  v_has_consent boolean;
begin
  if current_user = 'authenticated' then
    select m.role, m.profile_id, m.age_years
      into v_role, v_profile_id, v_age_years
    from public.family_members m
    where m.id = new.member_id
    for share;
    if v_role = 'child' then
      select c.guardian_confirmed_by
        into v_confirmed_by
      from public.family_progress_consents c
      where c.member_id = new.member_id
        and c.scope = 'progress_summary'
      for share;
      v_has_consent := found;
      if not v_has_consent
         or (v_profile_id is null
             and v_age_years is not null and v_age_years >= 18)
         or (v_profile_id is not null
             and v_age_years is not null and v_age_years < 18
             and v_confirmed_by is null) then
        raise exception
          'progress sharing requires active guardian consent';
      end if;
    end if;
  end if;
  return new;
end;
$$;
revoke all on function private.guard_member_progress_consent()
  from public;
revoke all on function private.guard_member_progress_consent()
  from anon;
grant execute on function private.guard_member_progress_consent()
  to authenticated;
grant execute on function private.guard_member_progress_consent()
  to service_role;

create trigger member_progress_consent_guard
  before insert or update on public.member_progress
  for each row
  execute function private.guard_member_progress_consent();

-- Seat changes that change the consent basis fail closed (see
-- header). Runs after the seat row update; deleting the consent
-- row purges the summary via the trigger above.
create or replace function private.guard_member_seat_change()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  -- A guardian seat with a stated age must state an adult age:
  -- a stated minor is never promoted to guardian, and a
  -- guardian's stated age is never edited below 18.
  if new.role = 'guardian'
     and new.age_years is not null and new.age_years < 18 then
    raise exception 'guardian seat requires an adult stated age'
      using errcode = 'check_violation';
  end if;
  if new.role = 'child' and (
    -- Demoted from guardian: any summary was self-shared as an
    -- adult seat, not consented as a child seat.
    old.role = 'guardian'
    -- Unlinked: consent was the account holder's; a guardian must
    -- now grant explicitly for the managed seat.
    or (old.profile_id is not null and new.profile_id is null)
    -- Guardian-managed seat now states an adult age: a guardian
    -- may not consent for an adult.
    or (new.profile_id is null
        and new.age_years is not null and new.age_years >= 18)
  ) then
    delete from public.family_progress_consents c
    where c.member_id = new.id;
    -- Belt and braces: the consent-delete trigger already purged
    -- the summary when a consent row existed.
    delete from public.member_progress p
    where p.member_id = new.id;
  elsif new.role = 'child'
        and new.profile_id is not null
        and new.age_years is not null and new.age_years < 18
        and exists (
          select 1
          from public.family_progress_consents c
          where c.member_id = new.id
            and c.guardian_confirmed_by is null
        ) then
    -- Linked seat now states a minor age and consent lacks the
    -- guardian confirmation: the summary is no longer authorized.
    -- The consent row stays as recorded assent, pending
    -- confirmation and an explicit re-push.
    delete from public.member_progress p
    where p.member_id = new.id;
  end if;
  return new;
end;
$$;
revoke all on function private.guard_member_seat_change()
  from public;
revoke all on function private.guard_member_seat_change()
  from anon;
grant execute on function private.guard_member_seat_change()
  to authenticated;
grant execute on function private.guard_member_seat_change()
  to service_role;

create trigger family_members_seat_change_guard
  after update of role, profile_id, age_years
  on public.family_members
  for each row
  execute function private.guard_member_seat_change();

-- RPC: grant consent to share a child seat's progress summary.
-- Guardian-managed seat: caller must be a family guardian.
-- Linked seat: caller must be the seat holder. One generic error
-- for unknown seat / wrong role / wrong caller, so the endpoint
-- is not an oracle for seat ids. A fresh grant resets any prior
-- guardian confirmation: re-consent is a new act, and a linked
-- minor needs confirmation again.
create or replace function public.grant_progress_consent(
  p_member_id uuid,
  p_consent_version int
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_member public.family_members%rowtype;
begin
  if v_uid is null then
    raise exception 'not authenticated';
  end if;
  if p_consent_version is null
     or p_consent_version not between 1 and 1000 then
    raise exception 'invalid consent version';
  end if;
  select m.* into v_member
  from public.family_members m
  where m.id = p_member_id
  for update;
  if not found or v_member.role <> 'child' then
    raise exception 'consent not allowed';
  end if;
  if v_member.profile_id is null then
    if v_member.age_years is not null and v_member.age_years >= 18 then
      raise exception 'consent not allowed';
    end if;
    if not private.is_family_guardian(v_member.family_id) then
      raise exception 'consent not allowed';
    end if;
  elsif v_member.profile_id <> v_uid then
    -- A guardian can never consent for a linked account.
    raise exception 'consent not allowed';
  end if;
  insert into public.family_progress_consents (
    member_id, scope, consent_version, granted_by, granted_at,
    guardian_confirmed_by, guardian_confirmed_at
  ) values (
    v_member.id, 'progress_summary', p_consent_version, v_uid,
    now(), null, null
  )
  on conflict (member_id) do update set
    scope = excluded.scope,
    consent_version = excluded.consent_version,
    granted_by = excluded.granted_by,
    granted_at = excluded.granted_at,
    guardian_confirmed_by = null,
    guardian_confirmed_at = null;
end;
$$;
revoke all on function public.grant_progress_consent(uuid, int)
  from public;
revoke all on function public.grant_progress_consent(uuid, int)
  from anon;
grant execute on function public.grant_progress_consent(uuid, int)
  to authenticated;

-- RPC: guardian confirmation for a linked minor's consent. Only
-- valid after the seat holder granted, only while the seat states
-- an under-18 age, and only by a family guardian (never the seat
-- holder: one seat per profile per family already separates them).
create or replace function public.confirm_progress_consent(
  p_member_id uuid
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_member public.family_members%rowtype;
  v_granted_by uuid;
begin
  if v_uid is null then
    raise exception 'not authenticated';
  end if;
  select m.* into v_member
  from public.family_members m
  where m.id = p_member_id
  for update;
  if not found
     or v_member.role <> 'child'
     or v_member.profile_id is null
     or v_member.age_years is null
     or v_member.age_years >= 18
     or not private.is_family_guardian(v_member.family_id) then
    raise exception 'consent not allowed';
  end if;
  select c.granted_by into v_granted_by
  from public.family_progress_consents c
  where c.member_id = v_member.id
  for update;
  if not found or v_granted_by <> v_member.profile_id then
    raise exception 'consent not allowed';
  end if;
  update public.family_progress_consents c
  set guardian_confirmed_by = v_uid,
      guardian_confirmed_at = now()
  where c.member_id = v_member.id;
end;
$$;
revoke all on function public.confirm_progress_consent(uuid)
  from public;
revoke all on function public.confirm_progress_consent(uuid)
  from anon;
grant execute on function public.confirm_progress_consent(uuid)
  to authenticated;

-- RPC: revoke consent. The seat holder or any family guardian may
-- revoke at any time; deleting the row purges the shared summary
-- in the same transaction. Returns whether a consent row existed.
create or replace function public.revoke_progress_consent(
  p_member_id uuid
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_member public.family_members%rowtype;
  v_deleted int;
begin
  if v_uid is null then
    raise exception 'not authenticated';
  end if;
  select m.* into v_member
  from public.family_members m
  where m.id = p_member_id
  for update;
  if not found
     or not (
       v_member.profile_id = v_uid
       or private.is_family_guardian(v_member.family_id)
     ) then
    raise exception 'consent not allowed';
  end if;
  delete from public.family_progress_consents c
  where c.member_id = v_member.id;
  get diagnostics v_deleted = row_count;
  return v_deleted > 0;
end;
$$;
revoke all on function public.revoke_progress_consent(uuid)
  from public;
revoke all on function public.revoke_progress_consent(uuid)
  from anon;
grant execute on function public.revoke_progress_consent(uuid)
  to authenticated;

-- Pre-existing summaries: rows written for child seats under
-- migrations 1-3, before any consent existed, must not outlive
-- this migration. No consent row can exist yet at apply time, so
-- every child summary is by definition unconsented; purge them
-- all in the same transaction. Guardians re-share only after an
-- explicit grant (+ confirmation where required) and re-push.
-- Guardian seats' own summaries are untouched.
delete from public.member_progress p
using public.family_members m
where m.id = p.member_id
  and m.role = 'child';
