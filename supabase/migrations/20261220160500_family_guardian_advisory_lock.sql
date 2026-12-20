-- Isghaa — Migration 6: per-family advisory lock for last-guardian
-- protection (review package 2026-12-20 v, family/accounts note).
--
-- The race this closes: migrations 1-5 check "is another guardian
-- left?" in two trigger functions without serializing concurrent
-- transactions. With exactly two guardians, two simultaneous
-- demotions (guardian -> child) each count 2 guardians under
-- READ COMMITTED (the other demotion is still uncommitted), both
-- pass, both commit, and the family is left with no guardian.
-- The same hole exists for two simultaneous guardian-seat
-- deletions, and for one demotion racing one deletion (including
-- an account-deletion cascade racing a demotion).
--
-- Fix: both functions now take pg_advisory_xact_lock on the family
-- id before re-checking the guardian count/existence, so the
-- check-and-modify sequence is serialized per family. The second
-- transaction waits for the first to commit or roll back, then its
-- re-check (a fresh READ COMMITTED snapshot, the PostgREST/
-- Supabase default and the same assumption the migration-3
-- family-size cap lock already relies on) sees the outcome and
-- rejects the demotion/removal that would orphan the family.
--
-- The lock key is deliberately the same expression the
-- migration-3 insert guard uses, hashtextextended(family_id::text,
-- 0): one lock domain per family, so seat inserts (invite
-- redemption), demotions, and seat deletions all serialize against
-- each other and cannot deadlock among themselves by acquiring
-- per-family locks in different orders. A 64-bit hash collision
-- between two families would only add harmless extra waiting.
-- The lock is transaction-scoped: released automatically on commit
-- or rollback, re-entrant within one transaction (multi-row
-- statements and cascades), and needs no unlock call.
--
-- Nothing else changes: same functions, same trigger bindings,
-- same error messages, same account-deletion semantics (deleting
-- the last guardian's account still removes the orphaned family
-- instead of blocking account deletion). No new tables, policies,
-- grants, or RPCs. A multi-family statement (e.g. account deletion
-- cascading seats in several families) acquires family locks in
-- cascade order; a concurrent statement taking them in the
-- opposite order can deadlock, in which case Postgres aborts one
-- transaction — a safe, retryable failure that never leaves a
-- family guardian-less.
--
-- Honest limit: written and statically tested only; NOT applied to
-- any live project by this change, and concurrency behaviour still
-- needs a staging run with two simultaneous sessions to prove.

-- Seat integrity on update (migration 3), now serialized per
-- family on the demotion path. Non-demotion updates (rename,
-- unlink a child, promotion) take no lock and are unchanged; a
-- promotion racing a demotion can only make the demotion reject
-- spuriously, never orphan the family.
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
     and current_user = 'authenticated' then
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

-- Last-guardian protection on delete (migration 3), now serialized
-- per family. The family-exists pre-check stays before the lock so
-- a whole-family deletion cascade (family row already gone in this
-- transaction) takes no lock at all; both conditions are then
-- re-checked after the lock, which is the check that decides.
create or replace function private.guard_last_guardian_delete()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if old.role = 'guardian'
     and exists (
       select 1 from public.families f where f.id = old.family_id
     ) then
    -- Serialize with concurrent demotions, seat deletions, and
    -- seat inserts for this family before deciding whether any
    -- guardian remains.
    perform pg_advisory_xact_lock(
      hashtextextended(old.family_id::text, 0));
    if exists (
         select 1 from public.families f where f.id = old.family_id
       )
       and not exists (
         select 1 from public.family_members m
         where m.family_id = old.family_id and m.role = 'guardian'
       ) then
      if old.profile_id is not null and exists (
        select 1 from public.profiles p where p.id = old.profile_id
      ) then
        raise exception
          'cannot remove the last guardian; delete the family instead';
      end if;
      delete from public.families f where f.id = old.family_id;
    end if;
  end if;
  return old;
end;
$$;
revoke all on function private.guard_last_guardian_delete() from public;
revoke all on function private.guard_last_guardian_delete() from anon;
grant execute on function private.guard_last_guardian_delete()
  to authenticated;
grant execute on function private.guard_last_guardian_delete()
  to service_role;
