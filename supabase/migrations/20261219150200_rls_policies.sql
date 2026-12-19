-- Isghaa — Migration 2/3: row level security.
--
-- Rules enforced here:
-- * RLS enabled on every table; no policy for anon, no USING (true).
-- * A user sees/edits only their own rows. Cross-family access is
--   impossible through the API roles: every family-scoped policy goes
--   through the security-definer helpers below (which also prevents
--   RLS recursion on family_members).
-- * Guardians manage their family; a linked child sees only their own
--   member row and progress, never siblings' progress and never
--   anyone's ayah_marks.
-- * Direct inserts that would bypass consent are not granted:
--   families are created via RPC, linked members via invite RPC,
--   guardian-managed members (profile_id null) by guardians only.
--
-- service_role bypasses RLS by design in Supabase; its key must never
-- ship in the app (see README). FORCE ROW LEVEL SECURITY is
-- deliberately not used: the security-definer RPCs/triggers in
-- migration 3 run as the table owner and must be able to write the
-- rows they are carefully scoped to write.

create or replace function private.is_family_guardian(p_family_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.family_members m
    where m.family_id = p_family_id
      and m.profile_id = auth.uid()
      and m.role = 'guardian'
  );
$$;

create or replace function private.is_family_member(p_family_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.family_members m
    where m.family_id = p_family_id
      and m.profile_id = auth.uid()
  );
$$;

-- Guardian of the member's family, or the linked account itself.
create or replace function private.can_view_member(p_member_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.family_members m
    where m.id = p_member_id
      and (
        m.profile_id = auth.uid()
        or private.is_family_guardian(m.family_id)
      )
  );
$$;

revoke all on function private.is_family_guardian(uuid) from public;
revoke all on function private.is_family_guardian(uuid) from anon;
grant execute on function private.is_family_guardian(uuid)
  to authenticated;
grant execute on function private.is_family_guardian(uuid)
  to service_role;

revoke all on function private.is_family_member(uuid) from public;
revoke all on function private.is_family_member(uuid) from anon;
grant execute on function private.is_family_member(uuid)
  to authenticated;
grant execute on function private.is_family_member(uuid)
  to service_role;

revoke all on function private.can_view_member(uuid) from public;
revoke all on function private.can_view_member(uuid) from anon;
grant execute on function private.can_view_member(uuid)
  to authenticated;
grant execute on function private.can_view_member(uuid)
  to service_role;

alter table public.profiles enable row level security;
alter table public.families enable row level security;
alter table public.family_members enable row level security;
alter table public.member_progress enable row level security;
alter table public.ayah_marks enable row level security;
alter table public.reading_state enable row level security;
alter table public.sync_tombstones enable row level security;
alter table public.family_invites enable row level security;

-- Supabase default privileges may grant anon/authenticated broad table
-- access on new public tables; reset to least privilege explicitly.
-- Grants and RLS are independent gates: both must allow an operation.
revoke all on public.profiles from public, anon, authenticated;
revoke all on public.families from public, anon, authenticated;
revoke all on public.family_members from public, anon, authenticated;
revoke all on public.member_progress from public, anon, authenticated;
revoke all on public.ayah_marks from public, anon, authenticated;
revoke all on public.reading_state from public, anon, authenticated;
revoke all on public.sync_tombstones from public, anon, authenticated;
revoke all on public.family_invites from public, anon, authenticated;

-- profiles: own row only; no delete grant (delete_my_account only).
grant select, insert, update on public.profiles to authenticated;
-- families: no insert grant (create_family RPC only).
grant select, update, delete on public.families to authenticated;
grant select, insert, update, delete on public.family_members
  to authenticated;
grant select, insert, update, delete on public.member_progress
  to authenticated;
grant select, insert, update, delete on public.ayah_marks
  to authenticated;
grant select, insert, update, delete on public.reading_state
  to authenticated;
grant select, insert, update, delete on public.sync_tombstones
  to authenticated;
grant select, insert, update, delete on public.family_invites
  to authenticated;

-- profiles ------------------------------------------------------------
create policy profiles_select_own on public.profiles
  for select to authenticated
  using (id = (select auth.uid()));

create policy profiles_insert_own on public.profiles
  for insert to authenticated
  with check (id = (select auth.uid()));

create policy profiles_update_own on public.profiles
  for update to authenticated
  using (id = (select auth.uid()))
  with check (id = (select auth.uid()));

-- families ------------------------------------------------------------
-- Members (guardian or linked child) may see the family row itself;
-- only guardians may rename or delete it. No insert policy: creation
-- is public.create_family() so the creator-guardian seat is atomic.
create policy families_select_member on public.families
  for select to authenticated
  using (private.is_family_member(id));

create policy families_update_guardian on public.families
  for update to authenticated
  using (private.is_family_guardian(id))
  with check (private.is_family_guardian(id));

create policy families_delete_guardian on public.families
  for delete to authenticated
  using (private.is_family_guardian(id));

-- family_members ------------------------------------------------------
-- Visible to the family's guardians and to the linked account itself;
-- a linked child does not enumerate siblings.
create policy family_members_select on public.family_members
  for select to authenticated
  using (
    profile_id = (select auth.uid())
    or private.is_family_guardian(family_id)
  );

-- Guardians add guardian-managed members only (profile_id null).
-- Linking an account requires that account to redeem an invite.
create policy family_members_insert_guardian on public.family_members
  for insert to authenticated
  with check (
    profile_id is null
    and role = 'child'
    and private.is_family_guardian(family_id)
  );

-- Guardians edit members; the migration-3 trigger additionally blocks
-- moving a member between families, attaching an arbitrary profile,
-- and demoting the last guardian. A linked account cannot edit its
-- own seat (display name lives on profiles); it may only leave.
create policy family_members_update_guardian on public.family_members
  for update to authenticated
  using (private.is_family_guardian(family_id))
  with check (private.is_family_guardian(family_id));

create policy family_members_delete on public.family_members
  for delete to authenticated
  using (
    profile_id = (select auth.uid())
    or private.is_family_guardian(family_id)
  );

-- member_progress -----------------------------------------------------
create policy member_progress_select on public.member_progress
  for select to authenticated
  using (private.can_view_member(member_id));

create policy member_progress_insert on public.member_progress
  for insert to authenticated
  with check (private.can_view_member(member_id));

create policy member_progress_update on public.member_progress
  for update to authenticated
  using (private.can_view_member(member_id))
  with check (private.can_view_member(member_id));

create policy member_progress_delete on public.member_progress
  for delete to authenticated
  using (private.can_view_member(member_id));

-- Owner-only sync tables ----------------------------------------------
create policy ayah_marks_all_own on public.ayah_marks
  for all to authenticated
  using (owner_id = (select auth.uid()))
  with check (owner_id = (select auth.uid()));

create policy reading_state_all_own on public.reading_state
  for all to authenticated
  using (owner_id = (select auth.uid()))
  with check (owner_id = (select auth.uid()));

create policy sync_tombstones_all_own on public.sync_tombstones
  for all to authenticated
  using (owner_id = (select auth.uid()))
  with check (owner_id = (select auth.uid()));

-- family_invites ------------------------------------------------------
-- Guardians only, and only for their own family; created_by must be
-- the caller so invites are attributable and die with that account.
create policy family_invites_select_guardian on public.family_invites
  for select to authenticated
  using (private.is_family_guardian(family_id));

create policy family_invites_insert_guardian on public.family_invites
  for insert to authenticated
  with check (
    created_by = (select auth.uid())
    and private.is_family_guardian(family_id)
  );

create policy family_invites_update_guardian on public.family_invites
  for update to authenticated
  using (private.is_family_guardian(family_id))
  with check (
    created_by = (select auth.uid())
    and private.is_family_guardian(family_id)
  );

create policy family_invites_delete_guardian on public.family_invites
  for delete to authenticated
  using (private.is_family_guardian(family_id));
