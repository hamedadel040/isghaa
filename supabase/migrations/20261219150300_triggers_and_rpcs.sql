-- Isghaa — Migration 3/3: guard triggers and RPCs.
--
-- All functions are security definer with an empty search_path and
-- fully qualified names, EXECUTE revoked from public/anon. The three
-- public RPCs are the only sanctioned paths for: creating a family
-- (atomic creator-guardian seat), linking an account into a family
-- (consent via invite code), and deleting an account (full cascade).

-- updated_at maintenance ----------------------------------------------
create trigger profiles_set_updated_at
  before update on public.profiles
  for each row execute function private.set_updated_at();
create trigger families_set_updated_at
  before update on public.families
  for each row execute function private.set_updated_at();
create trigger family_members_set_updated_at
  before update on public.family_members
  for each row execute function private.set_updated_at();
create trigger member_progress_set_updated_at
  before update on public.member_progress
  for each row execute function private.set_updated_at();
create trigger ayah_marks_set_updated_at
  before update on public.ayah_marks
  for each row execute function private.set_updated_at();
create trigger reading_state_set_updated_at
  before update on public.reading_state
  for each row execute function private.set_updated_at();

-- Profile auto-creation on signup. Display name/locale come from auth
-- metadata and are sanitized to satisfy the CHECK constraints; email
-- is deliberately not copied into public.profiles.
create or replace function private.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_name text := btrim(coalesce(
    new.raw_user_meta_data ->> 'display_name', ''));
  v_locale text := coalesce(new.raw_user_meta_data ->> 'locale', 'ar');
begin
  if char_length(v_name) < 1 then
    v_name := 'مستخدم إصغاء';
  end if;
  v_name := left(v_name, 40);
  if v_locale not in ('ar', 'en') then
    v_locale := 'ar';
  end if;
  insert into public.profiles (id, display_name, locale)
  values (new.id, v_name, v_locale)
  on conflict (id) do nothing;
  return new;
end;
$$;
revoke all on function private.handle_new_user() from public;
revoke all on function private.handle_new_user() from anon;
grant execute on function private.handle_new_user() to authenticated;
grant execute on function private.handle_new_user() to service_role;

create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function private.handle_new_user();

-- Family size cap (abuse bound; the local app caps at 200 members,
-- the shared server schema is stricter). Applies to every insert
-- path, including invite redemption.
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
  return new;
end;
$$;
revoke all on function private.guard_family_member_insert() from public;
revoke all on function private.guard_family_member_insert() from anon;
grant execute on function private.guard_family_member_insert()
  to authenticated;
grant execute on function private.guard_family_member_insert()
  to service_role;

create trigger family_members_guard_insert
  before insert on public.family_members
  for each row execute function private.guard_family_member_insert();

-- Seat integrity on update: no moving between families, no attaching
-- an arbitrary account (linking is invite-only; unlinking to null is
-- allowed for guardians), no demoting the last guardian.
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
  if old.role = 'guardian' and new.role = 'child' and (
    select count(*) from public.family_members m
    where m.family_id = old.family_id and m.role = 'guardian'
  ) <= 1 then
    raise exception 'cannot demote the last guardian';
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

create trigger family_members_guard_update
  before update on public.family_members
  for each row execute function private.guard_family_member_update();

-- Last-guardian protection on delete, without ever blocking account
-- deletion:
-- * Direct removal of the last guardian while their profile still
--   exists is rejected (transfer guardianship or delete the family).
-- * If the seat vanished because the account itself was deleted
--   (profile already gone) and no guardian remains, the family is
--   deleted too, so child data is never orphaned with nobody able
--   to manage or erase it. Linked children keep their own accounts
--   and personal progress; only the family rows cascade away.
-- * When the whole family is being deleted, the family row is
--   already gone and this trigger does nothing.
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
  return old;
end;
$$;
revoke all on function private.guard_last_guardian_delete() from public;
revoke all on function private.guard_last_guardian_delete() from anon;
grant execute on function private.guard_last_guardian_delete()
  to authenticated;
grant execute on function private.guard_last_guardian_delete()
  to service_role;

create trigger family_members_guard_last_guardian
  after delete on public.family_members
  for each row execute function private.guard_last_guardian_delete();

-- Points and wird target are guardian-controlled. A linked child may
-- report their own memorized/wird-done counts but cannot mint points
-- or lower their target. Trusted server paths (service_role, definer
-- RPCs) are exempt; direct API writes run as 'authenticated'.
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
  if current_user = 'authenticated' then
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

create trigger member_progress_guard
  before insert or update on public.member_progress
  for each row execute function private.guard_member_progress();

-- Ownership links are immutable through the API: a guardian renaming
-- a family cannot reattribute its creator, and an invite cannot be
-- moved to another family or another creator.
create or replace function private.guard_family_update()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if current_user = 'authenticated'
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

create trigger families_guard_update
  before update on public.families
  for each row execute function private.guard_family_update();

create or replace function private.guard_invite_update()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if current_user = 'authenticated' and (
    new.family_id is distinct from old.family_id
    or new.created_by is distinct from old.created_by
  ) then
    raise exception 'invite family and creator cannot change';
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

create trigger family_invites_guard_update
  before update on public.family_invites
  for each row execute function private.guard_invite_update();

-- RPC: create a family and seat the caller as guardian, atomically.
create or replace function public.create_family(
  p_name text,
  p_display_name text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_profile_name text;
  v_family_id uuid;
begin
  if v_uid is null then
    raise exception 'not authenticated';
  end if;
  select p.display_name into v_profile_name
  from public.profiles p where p.id = v_uid;
  if v_profile_name is null then
    raise exception 'profile not found';
  end if;
  if char_length(btrim(coalesce(p_name, ''))) not between 1 and 60 then
    raise exception 'invalid family name';
  end if;
  perform pg_advisory_xact_lock(hashtextextended(v_uid::text, 1));
  if (
    select count(*) from public.family_members m
    where m.profile_id = v_uid and m.role = 'guardian'
  ) >= 10 then
    raise exception 'guardian family limit reached';
  end if;
  insert into public.families (name, created_by)
  values (btrim(p_name), v_uid)
  returning id into v_family_id;
  insert into public.family_members
    (family_id, profile_id, role, display_name)
  values (
    v_family_id,
    v_uid,
    'guardian',
    left(btrim(coalesce(nullif(btrim(p_display_name), ''),
                         v_profile_name)), 40)
  );
  return v_family_id;
end;
$$;
revoke all on function public.create_family(text, text) from public;
revoke all on function public.create_family(text, text) from anon;
grant execute on function public.create_family(text, text)
  to authenticated;

-- RPC: redeem an invite code, linking the caller's account into the
-- family with the role the guardian chose. One generic error for
-- unknown/expired/exhausted codes so the endpoint is not an oracle.
-- Codes must be high-entropy (the app generates >= 128 bits; see
-- README); only the SHA-256 hash is ever stored.
create or replace function public.accept_family_invite(
  p_code text,
  p_display_name text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_profile_name text;
  v_invite public.family_invites%rowtype;
  v_member_id uuid;
begin
  if v_uid is null then
    raise exception 'not authenticated';
  end if;
  select p.display_name into v_profile_name
  from public.profiles p where p.id = v_uid;
  if v_profile_name is null then
    raise exception 'profile not found';
  end if;
  if p_code is null or char_length(p_code) not between 16 and 128 then
    raise exception 'invalid or expired invite';
  end if;
  select i.* into v_invite
  from public.family_invites i
  where i.code_hash =
          encode(sha256(convert_to(p_code, 'UTF8')), 'hex')
    and i.expires_at > now()
    and i.uses < i.max_uses
    -- A removed guardian's pre-made invites die with their seat:
    -- the creator must still be a guardian of this family.
    and exists (
      select 1 from public.family_members m
      where m.family_id = i.family_id
        and m.profile_id = i.created_by
        and m.role = 'guardian'
    )
  for update;
  if not found then
    raise exception 'invalid or expired invite';
  end if;
  if exists (
    select 1 from public.family_members m
    where m.family_id = v_invite.family_id
      and m.profile_id = v_uid
  ) then
    raise exception 'already a member of this family';
  end if;
  insert into public.family_members
    (family_id, profile_id, role, display_name)
  values (
    v_invite.family_id,
    v_uid,
    v_invite.role,
    left(btrim(coalesce(nullif(btrim(p_display_name), ''),
                         v_profile_name)), 40)
  )
  returning id into v_member_id;
  update public.family_invites i
  set uses = i.uses + 1
  where i.id = v_invite.id;
  return v_member_id;
end;
$$;
revoke all on function public.accept_family_invite(text, text)
  from public;
revoke all on function public.accept_family_invite(text, text)
  from anon;
grant execute on function public.accept_family_invite(text, text)
  to authenticated;

-- RPC: delete the caller's account completely. Deleting the
-- auth.users row cascades to profiles and everything owned by it
-- (seats, member progress, marks, reading state, tombstones,
-- invites they created); families they solely guarded are removed
-- by the last-guardian trigger, families with other guardians
-- survive without them. There is no soft-delete or retention copy
-- in this schema. The already-issued access JWT may remain
-- cryptographically valid until expiry, but every policy keys off
-- rows that no longer exist, so it can read and write nothing.
create or replace function public.delete_my_account()
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    raise exception 'not authenticated';
  end if;
  delete from auth.users u where u.id = v_uid;
  if not found then
    raise exception 'account not found';
  end if;
end;
$$;
revoke all on function public.delete_my_account() from public;
revoke all on function public.delete_my_account() from anon;
grant execute on function public.delete_my_account() to authenticated;
