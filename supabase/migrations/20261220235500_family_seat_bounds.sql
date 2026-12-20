-- Isghaa — Migration 11: linked-seat bounds and family
-- timestamp integrity (review package aj, 2026-12-20,
-- family/accounts/sync layer).
--
-- The holes this closes (all reachable through the sanctioned
-- API paths, not just direct table writes):
--
-- * The 10-guardian-family cap was enforced only in
--   create_family(). accept_family_invite() inserts a guardian
--   seat with no count check, and a family guardian could
--   promote a linked child seat to guardian in any number of
--   families — both bypass kFamilyMaxGuardianFamilies. Linked
--   child seats were likewise unbounded: enough accepted
--   invites pass the client's 500-seat snapshot fetch cap, after
--   which the whole family snapshot fails to load, including
--   the screen that would leave a family. Seat inserts now cap
--   an account at 10 guardian seats and 50 linked seats total
--   (serialized per profile), and promotion to guardian checks
--   the same guardian cap. The client additionally fetches
--   invites in 10-family chunks (10 x 50 invites = its 500-row
--   fetch cap) so a pre-cap account that is guardian in more
--   than 10 families with full invite lists still loads and
--   can leave/revoke instead of failing permanently.
-- * families.created_at was mutable by any family guardian
--   (guard_family_update protected created_by only), and
--   member_progress.updated_at / client_updated_at were
--   client-supplied on INSERT (set_updated_at guards UPDATE
--   only). The client rejects a family snapshot whose
--   timestamps fall outside 2020..2100, so one forged
--   future-dated row — e.g. a linked child inserting their own
--   summary with updated_at in year 9999 — permanently breaks
--   the snapshot for every guardian of that family, with no
--   in-app recovery. Creation times are now immutable through
--   the API, seat/progress insert timestamps are server facts,
--   and an implausible client_updated_at is normalized to the
--   server clock instead of poisoning the row.
--
-- Remediation at apply time mirrors the guards for the
-- timestamp rows only: out-of-range family creation times are
-- reset from the row's updated_at, and out-of-range progress
-- timestamps are reset to now(). Over-cap seats are NOT
-- deleted (removing someone from a family is their/guardian's
-- act, never a migration's); the caps only stop new growth,
-- and the client invite-chunk fix keeps such accounts
-- loadable so they can leave families themselves. Accounts
-- are not enabled for users yet, so no real account is
-- expected to be over cap.
--
-- Honest limit: written and statically tested only; NOT
-- applied to any live project by this change. Applying it is
-- the project owner's step, after which the real-user RLS
-- isolation script should be re-run. Child progress sharing
-- stays fail-closed client-side until that script passes.

-- Timestamp remediation (see header). Runs as the applying
-- admin (auth.uid() is null), so the API guards below do not
-- block it; set_updated_at bumps updated_at on touched rows.
update public.families
set created_at = least(
      greatest(updated_at, timestamptz '2020-01-01 00:00:00+00'),
      now())
where created_at < timestamptz '2020-01-01 00:00:00+00'
   or created_at > now();

update public.member_progress
set client_updated_at = case
      when client_updated_at is not null
       and (client_updated_at
              < timestamptz '2020-01-01 00:00:00+00'
            or client_updated_at
              > now() + interval '5 minutes')
      then now() else client_updated_at end,
    updated_at = now()
where (client_updated_at is not null
       and (client_updated_at
              < timestamptz '2020-01-01 00:00:00+00'
            or client_updated_at
              > now() + interval '5 minutes'))
   or updated_at < timestamptz '2020-01-01 00:00:00+00'
   or updated_at > now();

-- Seat insert guard (migration 3 version plus account caps):
-- per-family cap as before, then — for linked seats, which
-- only the create/accept RPCs insert — the account's guardian
-- and total linked-seat caps, serialized per profile so
-- parallel accepts/creates cannot race past them. A refused
-- insert rolls back the whole RPC, so a capped accept does
-- not consume the invite. Insert timestamps are server facts
-- on API writes (ordering/display never trusts a forged
-- creation time).
create or replace function private.guard_family_member_insert()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  -- Serialize seat inserts per family so parallel requests cannot
  -- race past the cap.
  perform pg_advisory_xact_lock(
    hashtextextended(new.family_id::text, 0));
  if (
    select count(*) from public.family_members m
    where m.family_id = new.family_id
  ) >= 50 then
    raise exception 'family member limit reached';
  end if;
  if new.profile_id is not null then
    perform pg_advisory_xact_lock(
      hashtextextended(new.profile_id::text, 4));
    if new.role = 'guardian' and (
      select count(*) from public.family_members m
      where m.profile_id = new.profile_id and m.role = 'guardian'
    ) >= 10 then
      raise exception 'guardian family limit reached';
    end if;
    if (
      select count(*) from public.family_members m
      where m.profile_id = new.profile_id
    ) >= 50 then
      raise exception 'linked seat limit reached';
    end if;
  end if;
  if auth.uid() is not null then
    new.created_at := now();
    new.updated_at := now();
  end if;
  return new;
end;
$$;
revoke all on function private.guard_family_member_insert()
  from public;
revoke all on function private.guard_family_member_insert()
  from anon;
grant execute on function private.guard_family_member_insert()
  to authenticated;
grant execute on function private.guard_family_member_insert()
  to service_role;

-- Seat integrity on update (migration 9 version plus the
-- promotion cap and immutable creation time): promoting a
-- linked child seat to guardian is the third path into a
-- guardian seat, so it checks the same 10-guardian cap,
-- serialized on the seat holder's profile lock.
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
  if auth.uid() is not null
     and new.created_at is distinct from old.created_at then
    raise exception 'family member creation time cannot change';
  end if;
  if old.role = 'child' and new.role = 'guardian'
     and new.profile_id is not null
     and auth.uid() is not null then
    perform pg_advisory_xact_lock(
      hashtextextended(new.profile_id::text, 4));
    if (
      select count(*) from public.family_members m
      where m.profile_id = new.profile_id and m.role = 'guardian'
    ) >= 10 then
      raise exception 'guardian family limit reached';
    end if;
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
revoke all on function private.guard_family_member_update()
  from public;
revoke all on function private.guard_family_member_update()
  from anon;
grant execute on function private.guard_family_member_update()
  to authenticated;
grant execute on function private.guard_family_member_update()
  to service_role;

-- Family creator and creation time are immutable through the
-- API (migration 9 version plus created_at).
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
  if auth.uid() is not null
     and new.created_at is distinct from old.created_at then
    raise exception 'family creation time cannot change';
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

-- Points and wird target are guardian-controlled (migration 9
-- version plus timestamp integrity): updated_at is a server
-- fact on insert too, and an implausible client_updated_at
-- (before 2020, or more than the client's 5-minute clock-skew
-- tolerance in the future) is normalized to the server clock
-- so it can never poison the family snapshot parse.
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
    if tg_op = 'INSERT' then
      new.updated_at := now();
    end if;
    if new.client_updated_at is not null
       and (new.client_updated_at
              < timestamptz '2020-01-01 00:00:00+00'
            or new.client_updated_at
              > now() + interval '5 minutes') then
      new.client_updated_at := now();
    end if;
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
