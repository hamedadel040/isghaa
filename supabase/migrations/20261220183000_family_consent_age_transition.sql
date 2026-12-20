-- Isghaa — Migration 7: an age edit must never activate a
-- linked minor's unconfirmed consent (review package
-- 2026-12-20, accounts/family/privacy layer).
--
-- The hole this closes: migration 5 makes a linked child seat
-- stating an under-18 age share progress only after the seat
-- holder grants AND a guardian confirms. But a guardian could
-- then edit that seat's age to NULL (clear it) or to an adult
-- age, and private.has_active_progress_consent /
-- guard_member_progress_consent would treat the still-
-- unconfirmed grant as active — sharing switched on by an age
-- edit, with no confirmation ever recorded and no fresh grant
-- by the seat holder under the new age basis. The same applied
-- in reverse order: grant while age unstated, guardian states
-- a minor age (summary purged, confirmation required), then
-- clears the age again and the old grant silently reactivates.
--
-- Fix, fail-closed like every other consent-basis change in
-- migration 5: when a linked child seat's stated age moves
-- from under-18 to unstated/adult while a consent row exists
-- WITHOUT guardian confirmation, the consent row (and, via
-- the migration-5 purge trigger, any summary) is deleted.
-- Sharing then needs a fresh explicit grant by the seat
-- holder under the new basis. A confirmed consent is
-- untouched: the two-person act already happened, and the
-- seat holder may revoke at any time. Guardian-managed seats
-- are unchanged (their grantor is a guardian; stating an
-- adult age already deletes consent in migration 5).
--
-- Nothing else changes: same trigger binding, same function
-- signature, no new tables/policies/grants/RPCs. The client
-- already maps the resulting server rejection to
-- consentRequired and re-reads the snapshot after the age
-- edit, so the seat shows "not granted" instead of active.
--
-- Honest limit: written and statically tested only; NOT
-- applied to any live project by this change (migrations 5
-- and 6 are also still unapplied live, so child sharing stays
-- fail-closed client-side until all three are applied and
-- the real-user RLS test passes).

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
    -- Linked seat's stated minor age was cleared or raised to
    -- adult while its consent lacks guardian confirmation: the
    -- age edit must not activate an unconfirmed grant. Delete
    -- the consent; a fresh grant by the seat holder under the
    -- new age basis is required. (A confirmed consent stands.)
    or (new.profile_id is not null
        and old.age_years is not null and old.age_years < 18
        and (new.age_years is null or new.age_years >= 18)
        and exists (
          select 1
          from public.family_progress_consents c
          where c.member_id = new.id
            and c.guardian_confirmed_by is null
        ))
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
