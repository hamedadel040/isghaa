-- Isghaa — Migration 10: server-side input bounds for the sync
-- tables and family invites (review package ai, 2026-12-20,
-- family/accounts/sync layer).
--
-- The holes this closes (all reachable by direct PostgREST writes
-- with the caller's own JWT, i.e. a buggy or compromised device
-- on the account, or plain accumulation over years of use):
--
-- * sync_tombstones.entity_key was free text (3-32 chars). Rows
--   with a non-canonical or impossible key ('001:1:memorized',
--   '999:999:memorized', arbitrary strings) are unbounded in
--   number, and the client rejects the whole tombstone fetch on
--   the first one it cannot parse (or on two spellings of the
--   same mark) — progress sync then fails permanently for the
--   account with no in-app recovery. deleted_at was also
--   client-supplied: a future-dated tombstone beats every real
--   mark row (whose updated_at is server time) forever, so the
--   mark can never be re-added.
-- * ayah_marks.created_at/updated_at were client-supplied on
--   INSERT (set_updated_at only guards UPDATE). A future-dated
--   updated_at beats every tombstone, so a deleted mark
--   resurrects on every sync. The mark/tombstone comparison is
--   only sound if both timestamps are server facts.
-- * stats_daily.day had no upper bound and rows per owner were
--   unbounded: future-dated rows crowd the client's newest-5000
--   window, and more than 5000 rows make the client reject the
--   stats fetch outright, permanently breaking that sync part.
--   The client itself never writes past tomorrow (local date)
--   and caps its snapshot at 5000 rows; the server now mirrors
--   both bounds.
-- * family_invites rows were unbounded per family and expired /
--   exhausted invites were never cleaned: a guardian creating
--   invites over years (or directly through the API) eventually
--   passes the client's 500-row fetch cap, after which the
--   whole family snapshot fails to load — including the screen
--   that would revoke the invites. Creating an invite now
--   first deletes that family's expired/exhausted invites and
--   caps the live remainder at 50 (the family member cap).
--
-- Remediation at apply time mirrors the guards: invalid
-- tombstones are deleted, non-canonical spellings are folded
-- onto the canonical key keeping the newest deleted_at, future
-- stats rows are deleted and each owner is trimmed to the
-- newest 5000, expired/exhausted invites are deleted and each
-- family is trimmed to its newest 50 invites. Nothing here
-- touches consent, progress summaries, or sharing state.
--
-- Honest limit: written and statically tested only; NOT
-- applied to any live project by this change. Applying it is
-- the project owner's step, after which the real-user RLS
-- isolation script should be re-run. Child progress sharing
-- stays fail-closed client-side until that script passes.

-- Tombstone remediation: drop keys that name no real mark, fold
-- leading-zero spellings onto the canonical key.
delete from public.sync_tombstones t
where case
  when t.entity_key ~ '^[0-9]{1,3}:[0-9]{1,3}:(memorized|bookmark)$'
  then not private.is_valid_ayah(
    split_part(t.entity_key, ':', 1)::int,
    split_part(t.entity_key, ':', 2)::int)
  else true
end;

delete from public.sync_tombstones t
using (
  select owner_id, entity, entity_key,
    row_number() over (
      partition by owner_id, entity,
        (split_part(entity_key, ':', 1)::int)::text || ':' ||
        (split_part(entity_key, ':', 2)::int)::text || ':' ||
        split_part(entity_key, ':', 3)
      order by deleted_at desc,
        (entity_key =
          (split_part(entity_key, ':', 1)::int)::text || ':' ||
          (split_part(entity_key, ':', 2)::int)::text || ':' ||
          split_part(entity_key, ':', 3)) desc
    ) as rn
  from public.sync_tombstones
) ranked
where t.owner_id = ranked.owner_id
  and t.entity = ranked.entity
  and t.entity_key = ranked.entity_key
  and ranked.rn > 1;

update public.sync_tombstones t
set entity_key =
  (split_part(t.entity_key, ':', 1)::int)::text || ':' ||
  (split_part(t.entity_key, ':', 2)::int)::text || ':' ||
  split_part(t.entity_key, ':', 3)
where t.entity_key <>
  (split_part(t.entity_key, ':', 1)::int)::text || ':' ||
  (split_part(t.entity_key, ':', 2)::int)::text || ':' ||
  split_part(t.entity_key, ':', 3);

-- Stats remediation: no future days, newest 5000 rows per owner.
delete from public.stats_daily
where day > current_date + 2;

delete from public.stats_daily s
using (
  select owner_id, day, kind,
    row_number() over (
      partition by owner_id order by day desc, kind asc
    ) as rn
  from public.stats_daily
) ranked
where s.owner_id = ranked.owner_id
  and s.day = ranked.day
  and s.kind = ranked.kind
  and ranked.rn > 5000;

-- Invite remediation: expired/exhausted invites are dead codes;
-- keep at most the newest 50 per family.
delete from public.family_invites
where expires_at <= now() or uses >= max_uses;

delete from public.family_invites i
using (
  select id,
    row_number() over (
      partition by family_id order by created_at desc, id desc
    ) as rn
  from public.family_invites
) ranked
where i.id = ranked.id and ranked.rn > 50;

-- Tombstone guard: canonical key naming a real mark, and a
-- server-clock deleted_at, on every API write. The upsert the
-- client sends (merge-duplicates) refreshes deleted_at through
-- the UPDATE path, which is the re-delete time the merge wants.
create or replace function private.guard_sync_tombstone()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if auth.uid() is not null then
    if new.entity_key !~
        '^[1-9][0-9]{0,2}:[1-9][0-9]{0,2}:(memorized|bookmark)$'
       or not private.is_valid_ayah(
         split_part(new.entity_key, ':', 1)::int,
         split_part(new.entity_key, ':', 2)::int) then
      raise exception 'invalid tombstone entity key'
        using errcode = 'check_violation';
    end if;
    new.deleted_at := now();
  end if;
  return new;
end;
$$;
revoke all on function private.guard_sync_tombstone() from public;
revoke all on function private.guard_sync_tombstone() from anon;
grant execute on function private.guard_sync_tombstone()
  to authenticated;
grant execute on function private.guard_sync_tombstone()
  to service_role;

create trigger sync_tombstones_guard
  before insert or update on public.sync_tombstones
  for each row execute function private.guard_sync_tombstone();

-- Mark timestamps are server facts on insert too (UPDATE was
-- already covered by set_updated_at): the tombstone comparison
-- must never see a forged future updated_at.
create or replace function private.guard_ayah_mark_insert()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if auth.uid() is not null then
    new.created_at := now();
    new.updated_at := now();
  end if;
  return new;
end;
$$;
revoke all on function private.guard_ayah_mark_insert() from public;
revoke all on function private.guard_ayah_mark_insert() from anon;
grant execute on function private.guard_ayah_mark_insert()
  to authenticated;
grant execute on function private.guard_ayah_mark_insert()
  to service_role;

create trigger ayah_marks_guard_insert
  before insert on public.ayah_marks
  for each row execute function private.guard_ayah_mark_insert();

-- Stats guard: day not in the future (client writes at most
-- local tomorrow; current_date is UTC, so +2 covers every
-- timezone), and at most 5000 rows per owner. The advisory
-- lock serializes inserts per owner so parallel requests
-- cannot race past the cap; an upsert of an existing row is
-- always allowed (the BEFORE INSERT trigger fires before the
-- conflict resolves to an update).
create or replace function private.guard_stats_daily()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if auth.uid() is not null then
    if new.day > current_date + 2 then
      raise exception 'stats day cannot be in the future'
        using errcode = 'check_violation';
    end if;
    if tg_op = 'INSERT' then
      perform pg_advisory_xact_lock(
        hashtextextended(new.owner_id::text, 2));
      if not exists (
           select 1 from public.stats_daily s
           where s.owner_id = new.owner_id
             and s.day = new.day
             and s.kind = new.kind)
         and (
           select count(*) from public.stats_daily s
           where s.owner_id = new.owner_id
         ) >= 5000 then
        raise exception 'stats row limit reached';
      end if;
    end if;
  end if;
  return new;
end;
$$;
revoke all on function private.guard_stats_daily() from public;
revoke all on function private.guard_stats_daily() from anon;
grant execute on function private.guard_stats_daily()
  to authenticated;
grant execute on function private.guard_stats_daily()
  to service_role;

create trigger stats_daily_guard
  before insert or update on public.stats_daily
  for each row execute function private.guard_stats_daily();

-- Invite insert guard (migration 9 version plus bounds):
-- server clock and zero uses as before, then the family's dead
-- invites are deleted and the live remainder is capped at 50,
-- serialized per family so parallel creates cannot race past.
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
    perform pg_advisory_xact_lock(
      hashtextextended(new.family_id::text, 3));
    delete from public.family_invites i
    where i.family_id = new.family_id
      and (i.expires_at <= now() or i.uses >= i.max_uses);
    if (
      select count(*) from public.family_invites i
      where i.family_id = new.family_id
    ) >= 50 then
      raise exception 'family invite limit reached';
    end if;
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
