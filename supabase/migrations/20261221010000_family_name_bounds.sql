-- Isghaa — Migration 12: raw-length and visible-content bounds
-- for family/profile names (specialist review, 2026-12-21,
-- family/accounts/sync layer).
--
-- The hole this closes (reachable by direct PostgREST writes with
-- a guardian's own JWT, bypassing the client's name validation):
--
-- * The name CHECKs measured only btrim(name): char_length of the
--   trimmed value had to be 1..60 (families) / 1..40 (members,
--   profiles), but the RAW stored value was unbounded. A guardian
--   could rename a family to repeat(' ', 100000) || 'a' — or pad
--   a member display_name the same way — and the row passed every
--   server constraint while the client's strict snapshot parser
--   (raw length cap = 2x the name cap, then sanitize) rejected
--   the WHOLE family snapshot for every member, including the
--   screen that would rename it back. No in-app recovery.
-- * A name made only of bidi/control characters (e.g. one
--   U+202E) also passed btrim length checks, then sanitized to
--   empty on the client — the same permanent snapshot failure
--   from a single character. The signup trigger could mint such
--   a profile name from auth metadata, after which create_family
--   / accept_family_invite copied it into a seat.
--
-- Fix: one shared cleaning function mirroring the client's
-- sanitizeServerName (strip control/bidi/format characters,
-- collapse whitespace, trim), BEFORE INSERT/UPDATE guard
-- triggers that normalize every stored name to its cleaned,
-- length-capped form (profiles fall back to the default display
-- name on insert so a crafted signup metadata name can never
-- fail account creation; family/member names with no visible
-- content are refused), and CHECK constraints as a backstop so
-- the raw stored length and visible content are bounded even if
-- a future writer bypasses the triggers. Honest client names
-- are unaffected: the client already trims, rejects control
-- characters, and caps by runes — only internal double spaces
-- now collapse server-side, as they already do for local family
-- names.
--
-- Remediation at apply time mirrors the guards: existing names
-- are cleaned and truncated, and a name with no visible content
-- becomes a neutral fallback ('عائلة' / 'عضو' / 'مستخدم إصغاء')
-- instead of poisoning every snapshot that contains it. No
-- consent, progress, seat, or invite row is touched.
--
-- Honest limit: written and statically tested only; NOT
-- applied to any live project by this change. Applying it is
-- the project owner's step (after migrations 10 and 11), after
-- which the real-user RLS isolation script should be re-run.
-- Child progress sharing stays fail-closed client-side until
-- that script passes.

-- Shared name cleaning, mirroring the client: control/bidi/
-- format characters become spaces, whitespace runs collapse to
-- one space, ends trim. The character class is built with chr()
-- so the ranges are exact code points (U+0001..U+001F, U+007F,
-- U+061C, U+200E, U+200F, U+202A..U+202E, U+2066..U+2069,
-- U+FEFF) without depending on regex unicode-escape support.
-- Unicode spaces the client's trim() removes (U+00A0, U+1680,
-- U+2000..U+200A, U+202F, U+205F, U+3000) are in the class
-- too: a name of only those sanitized to empty on the client
-- exactly like a control-only name.
create or replace function private.clean_display_name(p_name text)
returns text
language plpgsql
immutable
set search_path = ''
as $$
declare
  v_controls text :=
    '[' || chr(1) || '-' || chr(31) || chr(127) || chr(1564)
        || chr(8206) || chr(8207)
        || chr(8234) || '-' || chr(8238)
        || chr(8294) || '-' || chr(8297)
        || chr(65279)
        || chr(160) || chr(5760)
        || chr(8192) || '-' || chr(8202)
        || chr(8239) || chr(8287) || chr(12288) || ']';
begin
  return pg_catalog.btrim(
    pg_catalog.regexp_replace(
      pg_catalog.regexp_replace(
        coalesce(p_name, ''), v_controls, ' ', 'g'),
      '\s+', ' ', 'g'));
end;
$$;
revoke all on function private.clean_display_name(text) from public;
revoke all on function private.clean_display_name(text) from anon;
grant execute on function private.clean_display_name(text)
  to authenticated;
grant execute on function private.clean_display_name(text)
  to service_role;

-- Remediation (see header). Runs as the applying admin
-- (auth.uid() is null); the existing update guards do not block
-- name-only changes, and set_updated_at bumps updated_at.
update public.families
set name = coalesce(
      nullif(left(private.clean_display_name(name), 60), ''),
      'عائلة')
where name is distinct from coalesce(
      nullif(left(private.clean_display_name(name), 60), ''),
      'عائلة');

update public.family_members
set display_name = coalesce(
      nullif(left(private.clean_display_name(display_name), 40), ''),
      'عضو')
where display_name is distinct from coalesce(
      nullif(left(private.clean_display_name(display_name), 40), ''),
      'عضو');

update public.profiles
set display_name = coalesce(
      nullif(left(private.clean_display_name(display_name), 40), ''),
      'مستخدم إصغاء')
where display_name is distinct from coalesce(
      nullif(left(private.clean_display_name(display_name), 40), ''),
      'مستخدم إصغاء');

-- Normalize-on-write guards. No auth.uid() condition: the
-- stored shape is a data invariant, not an API privilege, so
-- RPC inserts (create_family / accept_family_invite seat names,
-- the signup profile trigger) and direct writes alike store
-- only the cleaned form.
create or replace function private.guard_family_name()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  new.name := left(private.clean_display_name(new.name), 60);
  if new.name = '' then
    raise exception 'family name has no visible content'
      using errcode = 'check_violation';
  end if;
  return new;
end;
$$;
revoke all on function private.guard_family_name() from public;
revoke all on function private.guard_family_name() from anon;
grant execute on function private.guard_family_name()
  to authenticated;
grant execute on function private.guard_family_name()
  to service_role;

create trigger families_name_guard
  before insert or update on public.families
  for each row execute function private.guard_family_name();

create or replace function private.guard_member_display_name()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  new.display_name :=
    left(private.clean_display_name(new.display_name), 40);
  if new.display_name = '' then
    raise exception 'member display name has no visible content'
      using errcode = 'check_violation';
  end if;
  return new;
end;
$$;
revoke all on function private.guard_member_display_name()
  from public;
revoke all on function private.guard_member_display_name()
  from anon;
grant execute on function private.guard_member_display_name()
  to authenticated;
grant execute on function private.guard_member_display_name()
  to service_role;

create trigger family_members_name_guard
  before insert or update on public.family_members
  for each row execute function private.guard_member_display_name();

create or replace function private.guard_profile_display_name()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  new.display_name :=
    left(private.clean_display_name(new.display_name), 40);
  if new.display_name = '' then
    if tg_op = 'INSERT' then
      -- Signup metadata must never fail account creation: the
      -- same fallback handle_new_user uses for a missing name.
      new.display_name := 'مستخدم إصغاء';
    else
      raise exception
        'profile display name has no visible content'
        using errcode = 'check_violation';
    end if;
  end if;
  return new;
end;
$$;
revoke all on function private.guard_profile_display_name()
  from public;
revoke all on function private.guard_profile_display_name()
  from anon;
grant execute on function private.guard_profile_display_name()
  to authenticated;
grant execute on function private.guard_profile_display_name()
  to service_role;

create trigger profiles_name_guard
  before insert or update on public.profiles
  for each row execute function private.guard_profile_display_name();

-- Backstop CHECKs: raw stored length bounded (not just the
-- trimmed length) and some visible content present, even for a
-- writer that somehow bypasses the guard triggers.
alter table public.families
  add constraint families_name_raw_bounded
  check (
    char_length(name) between 1 and 60
    and private.clean_display_name(name) <> ''
  );

alter table public.family_members
  add constraint family_members_display_name_raw_bounded
  check (
    char_length(display_name) between 1 and 40
    and private.clean_display_name(display_name) <> ''
  );

alter table public.profiles
  add constraint profiles_display_name_raw_bounded
  check (
    char_length(display_name) between 1 and 40
    and private.clean_display_name(display_name) <> ''
  );
