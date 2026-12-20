-- Isghaa — STAGING-ONLY rollback: drop the whole optional-accounts
-- schema (tables, RPCs, private helpers, migration history).
--
-- WARNING: destructive. Only for a staging database with no real
-- user data. Once real accounts exist, rollback is a backup restore
-- or a forward migration — never this file (see supabase/STAGING.md).
-- Take a backup/snapshot first even on staging.
--
-- Guarded: refuses to run unless the session explicitly sets
--   select set_config('isghaa.rollback_confirm',
--                     'DROP ISGHAA STAGING', false);
-- in the SAME psql session before including this file, e.g.:
--   psql -X -v ON_ERROR_STOP=1 \
--     -c "select set_config('isghaa.rollback_confirm',
--                           'DROP ISGHAA STAGING', false)" \
--     -f supabase/scripts/staging_rollback.sql
-- (connection via PG* environment; no password on the command line)
--
-- Drops only objects these migrations created, by name, without
-- CASCADE on the private schema: if anything unexpected lives there,
-- the final DROP SCHEMA fails and the whole transaction rolls back.

begin;
set local lock_timeout = '10s';
set local statement_timeout = '120s';

do $$
begin
  if current_setting('isghaa.rollback_confirm', true)
       is distinct from 'DROP ISGHAA STAGING' then
    raise exception
      'rollback guard: set isghaa.rollback_confirm first '
      '(see header of staging_rollback.sql)';
  end if;
end $$;

drop trigger if exists on_auth_user_created on auth.users;

-- Children before parents so plain RESTRICT drops succeed.
drop table if exists public.family_progress_consents;
drop table if exists public.stats_daily;
drop table if exists public.hifz_plan_state;
drop table if exists public.family_invites;
drop table if exists public.sync_tombstones;
drop table if exists public.reading_state;
drop table if exists public.ayah_marks;
drop table if exists public.member_progress;
drop table if exists public.family_members;
drop table if exists public.families;
drop table if exists public.profiles;

drop function if exists public.create_family(text, text);
drop function if exists public.accept_family_invite(text, text);
drop function if exists public.delete_my_account();
drop function if exists public.grant_progress_consent(uuid, int);
drop function if exists public.confirm_progress_consent(uuid);
drop function if exists public.revoke_progress_consent(uuid);

drop table if exists private.isghaa_migration_history;

drop function if exists private.guard_stats_daily();
drop function if exists private.guard_ayah_mark_insert();
drop function if exists private.guard_sync_tombstone();
drop function if exists private.guard_member_seat_change();
drop function if exists private.guard_member_progress_consent();
drop function if exists private.purge_progress_on_consent_delete();
drop function if exists private.has_active_progress_consent(uuid);
drop function if exists private.guard_invite_insert();
drop function if exists private.guard_invite_update();
drop function if exists private.guard_family_update();
drop function if exists private.guard_member_progress();
drop function if exists private.guard_last_guardian_delete();
drop function if exists private.guard_family_member_update();
drop function if exists private.guard_family_member_insert();
drop function if exists private.handle_new_user();
drop function if exists private.can_view_member(uuid);
drop function if exists private.is_family_member(uuid);
drop function if exists private.is_family_guardian(uuid);
drop function if exists private.set_updated_at();
drop function if exists private.is_valid_ayah(int, int);

-- No CASCADE on purpose (see header).
drop schema if exists private;

commit;
