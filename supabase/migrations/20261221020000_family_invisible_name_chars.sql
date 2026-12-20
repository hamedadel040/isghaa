-- Isghaa — Migration 13: invisible-format characters in
-- family/profile names (specialist review, 2026-12-21,
-- family/kids/accounts/sync layer).
--
-- The hole this closes (reachable by direct PostgREST writes
-- with a guardian's own JWT, bypassing client validation):
-- migration 12's clean_display_name strips control/bidi
-- characters and unicode spaces, but not invisible format
-- characters — zero-width space (U+200B), word joiner and
-- invisible operators (U+2060..U+2064), variation selectors
-- (U+FE00..U+FE0F), tag characters (U+E0001, U+E0020..U+E007F),
-- braille blank (U+2800), soft hyphen (U+00AD), Hangul fillers,
-- and their kin. A name made only of those stored cleanly,
-- rendered blank for every member, and — once the client
-- learned to strip them in the same review — sanitized to empty
-- in the client's strict snapshot parser, rejecting the WHOLE
-- family snapshot including the screen that would rename it
-- back. That is the snapshot-poisoning class migration 12
-- closed, through the remaining character families.
--
-- Fix: replace clean_display_name with the same function plus
-- the invisible-format class, exactly mirroring the client's
-- sanitizeServerName set. The guard triggers and CHECK
-- backstops from migration 12 already call this function, so
-- replacing it extends every write path (RPC inserts, signup
-- trigger, direct writes) with no trigger changes. Existing
-- rows are remediated like migration 12: cleaned, truncated,
-- and a name with no visible content becomes the same neutral
-- fallback ('عائلة' / 'عضو' / 'مستخدم إصغاء'). No consent,
-- progress, seat, or invite row is touched.
--
-- U+200C/U+200D (ZWNJ/ZWJ) are deliberately NOT stripped:
-- legitimate orthography in Arabic-script names and emoji
-- sequences, on the client and here alike.
--
-- Honest limit: written and statically tested only; NOT
-- applied to any live project by this change. Applying it is
-- the project owner's step, after migrations 10, 11 and 12,
-- after which the real-user RLS isolation script should be
-- re-run. Child progress sharing stays fail-closed client-side
-- until that script passes.

-- Shared name cleaning, mirroring the client: control/bidi/
-- format/invisible characters become spaces, whitespace runs
-- collapse to one space, ends trim. The character class is
-- built with chr() so the ranges are exact code points without
-- depending on regex unicode-escape support: U+0001..U+001F,
-- U+007F, U+00AD, U+034F, U+061C, U+115F, U+1160,
-- U+17B4..U+17B5, U+180B..U+180F, U+200B, U+200E, U+200F,
-- U+202A..U+202E, U+2060..U+2064, U+2066..U+2069, U+2800,
-- U+3164, U+FE00..U+FE0F, U+FEFF, U+FFA0, U+FFF0..U+FFFB,
-- U+1BCA0..U+1BCA3, U+1D173..U+1D17A, U+E0001,
-- U+E0020..U+E007F, plus the unicode spaces the client's
-- trim() removes (U+00A0, U+1680, U+2000..U+200A, U+202F,
-- U+205F, U+3000). ZWNJ/ZWJ (U+200C/U+200D) are absent on
-- purpose (see header).
create or replace function private.clean_display_name(p_name text)
returns text
language plpgsql
immutable
set search_path = ''
as $$
declare
  v_controls text :=
    '[' || chr(1) || '-' || chr(31) || chr(127) || chr(173)
        || chr(847) || chr(1564) || chr(4447) || chr(4448)
        || chr(6068) || '-' || chr(6069)
        || chr(6155) || '-' || chr(6159)
        || chr(8203) || chr(8206) || chr(8207)
        || chr(8234) || '-' || chr(8238)
        || chr(8288) || '-' || chr(8292)
        || chr(8294) || '-' || chr(8297)
        || chr(10240) || chr(12644)
        || chr(65024) || '-' || chr(65039)
        || chr(65279) || chr(65440)
        || chr(65520) || '-' || chr(65531)
        || chr(113824) || '-' || chr(113827)
        || chr(118995) || '-' || chr(119002)
        || chr(917505)
        || chr(917536) || '-' || chr(917631)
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
-- (auth.uid() is null); the name guards normalize again on
-- update, and set_updated_at bumps updated_at.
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
