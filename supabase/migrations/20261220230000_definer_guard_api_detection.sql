-- Isghaa — Migration 9: API-write detection inside SECURITY
-- DEFINER guard triggers must not key on current_user
-- (review package ah, 2026-12-20, family/accounts layer).
--
-- The hole this closes: migrations 3/5/6 guard triggers are
-- SECURITY DEFINER functions, and inside a definer function
-- current_user is the function OWNER — postgres, when the
-- migrations are applied the documented way — never the
-- 'authenticated' API role. Every guard keyed on
-- current_user = 'authenticated' was therefore dead for direct
-- PostgREST writes, while the static tests only asserted the
-- guard strings existed:
--   * guard_family_member_update: a guardian could attach ANY
--     account to a child seat by direct UPDATE, bypassing
--     invite-only linking (the linked person never consented
--     to join the family).
--   * guard_member_progress_consent: a child's progress
--     summary could be written with no consent at all — child
--     sharing was not fail-closed server-side.
--   * guard_member_progress: a linked child could mint points
--     / change their wird target.
--   * guard_family_update / guard_invite_update: family
--     creator and invite family/creator were mutable.
-- The RLS policies themselves were unaffected (they key on
-- auth.uid()), so this was a guard-layer bypass, not a
-- cross-family read.
--
-- Fix: detect an API write by auth.uid() — the JWT subject,
-- which definer execution does not change. Direct API writes
-- and RPC calls carry it; service_role (no sub claim) and
-- direct admin SQL (no JWT settings) stay exempt, exactly the
-- trusted paths the old check intended. No sanctioned RPC
-- writes the guarded rows except accept_family_invite's
-- uses increment, which the invite guard now explicitly
-- permits as the ONLY invite mutation: code_hash, role,
-- max_uses, uses (other than +1), expiry and creation time
-- are immutable through the API, so a leaked invite cannot be
-- resurrected, extended, or promoted to a guardian invite —
-- delete and recreate instead (the client's revoke already
-- deletes). A new insert guard forces created_at to the
-- server clock and uses to 0 for API inserts, so the 7-day
-- expiry CHECK cannot be measured from a forged future start.
--
-- Remediation at apply time: any child summary that exists
-- without active consent (written while the consent guard was
-- dead, if migrations 5-8 were ever applied without this one)
-- is purged in the same transaction, mirroring migration 5's
-- pre-existing-summary purge. Seats a guardian may have
-- linked directly cannot be distinguished from invite-linked
-- seats after the fact; the consent purge still stops their
-- sharing until a real grant (+ confirmation) and re-push.
--
-- Honest limit: written and statically tested only; NOT
-- applied to any live project by this change (migrations 5-8
-- are also still unapplied live). Child sharing must stay
-- fail-closed client-side until migrations 5-9 are all
-- applied AND the real-user RLS isolation script passes —
-- applying 5-8 without 9 would enable sharing behind dead
-- guards. The isolation script now grants consent before its
-- progress writes and asserts the direct-link / no-consent /
-- invite-reset rejections this migration restores.

-- Seat integrity on update (migration 6 version, advisory lock
-- included), with working API-write detection.
create or replace function private.guard_family_member_update()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.family_id is distinct from old.family_id then
    raise exception 'family member cannot move between families';
  end if;
  if new.profile_id is distinct from old.profile_id
     and new.profile_id is not null
     and auth.uid() is not null then
    raise exception 'linking an account requires an invite';
  end if;
  if old.role = 'guardian' and new.role = 'child' then
    -- Serialize demotions/deletions/inserts for this family before
    -- counting guardians, so two concurrent demotions of the last
    -- two guardians cannot both pass the count check.
    perform pg_advisory_xact_lock(
      hashtextextended(old.family_id::text, 0));
    if (
      select count(*) from public.family_members m
      where m.family_id = old.family_id and m.role = 'guardian'
    ) <= 1 then
      raise exception 'cannot demote the last guardian';
    end if;
  end if;
  return new;
end;
$$;
revoke all on function private.guard_family_member_update() from public;
revoke all on function private.guard_family_member_update() from anon;
grant execute on function private.guard_family_member_update()
  to authenticated;
grant execute on function private.guard_family_member_update()
  to service_role;

-- Points and wird target are guardian-controlled (migration 3),
-- with working API-write detection.
create or replace function private.guard_member_progress()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_family_id uuid;
begin
  if auth.uid() is not null then
    new.updated_by := auth.uid();
  end if;
  if auth.uid() is not null then
    if tg_op = 'UPDATE'
       and new.member_id is distinct from old.member_id then
      raise exception 'progress cannot move between members';
    end if;
    select m.family_id into v_family_id
    from public.family_members m
    where m.id = new.member_id;
    if not private.is_family_guardian(v_family_id) then
      if tg_op = 'INSERT' then
        if new.points <> 0 or new.wird_target_ayahs <> 0 then
          raise exception
            'points and wird target are set by a guardian';
        end if;
      elsif new.points is distinct from old.points
         or new.wird_target_ayahs
              is distinct from old.wird_target_ayahs then
        raise exception 'points and wird target are set by a guardian';
      end if;
    end if;
  end if;
  return new;
end;
$$;
revoke all on function private.guard_member_progress() from public;
revoke all on function private.guard_member_progress() from anon;
grant execute on function private.guard_member_progress()
  to authenticated;
grant execute on function private.guard_member_progress()
  to service_role;

-- Family creator is immutable through the API (migration 3),
-- with working API-write detection.
create or replace function private.guard_family_update()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if auth.uid() is not null
     and new.created_by is distinct from old.created_by then
    raise exception 'family creator cannot change';
  end if;
  return new;
end;
$$;
revoke all on function private.guard_family_update() from public;
revoke all on function private.guard_family_update() from anon;
grant execute on function private.guard_family_update()
  to authenticated;
grant execute on function private.guard_family_update()
  to service_role;

-- Invites are immutable through the API except the redemption
-- increment (migration 3 covered family/creator only, behind
-- the same dead check). Revoking is a DELETE, as the client
-- already does; changing anything else means delete + recreate
-- with a fresh code.
create or replace function private.guard_invite_update()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if auth.uid() is not null and (
    new.id is distinct from old.id
    or new.family_id is distinct from old.family_id
    or new.created_by is distinct from old.created_by
    or new.code_hash is distinct from old.code_hash
    or new.role is distinct from old.role
    or new.max_uses is distinct from old.max_uses
    or new.expires_at is distinct from old.expires_at
    or new.created_at is distinct from old.created_at
    or (new.uses <> old.uses and new.uses <> old.uses + 1)
  ) then
    raise exception
      'invite cannot be edited; delete it and create a new one';
  end if;
  return new;
end;
$$;
revoke all on function private.guard_invite_update() from public;
revoke all on function private.guard_invite_update() from anon;
grant execute on function private.guard_invite_update()
  to authenticated;
grant execute on function private.guard_invite_update()
  to service_role;

-- Invite creation time and use count are server facts, not
-- client claims: a future-dated created_at would measure the
-- 7-day expiry CHECK from a forged start and keep a leaked
-- code alive for years.
create or replace function private.guard_invite_insert()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if auth.uid() is not null then
    new.created_at := now();
    new.uses := 0;
  end if;
  return new;
end;
$$;
revoke all on function private.guard_invite_insert() from public;
revoke all on function private.guard_invite_insert() from anon;
grant execute on function private.guard_invite_insert()
  to authenticated;
grant execute on function private.guard_invite_insert()
  to service_role;

create trigger family_invites_guard_insert
  before insert on public.family_invites
  for each row execute function private.guard_invite_insert();

-- The consent enforcement point (migration 5), with working
-- API-write detection. Locks seat (FOR SHARE) and consent
-- (FOR SHARE) so a concurrent revoke/confirm/seat-change
-- serializes against this write.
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
  if auth.uid() is not null then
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

-- Remediation: child summaries without active consent must not
-- outlive this migration (see header). Guardian seats' own
-- summaries are untouched.
delete from public.member_progress p
using public.family_members m
where m.id = p.member_id
  and m.role = 'child'
  and not private.has_active_progress_consent(m.id);
