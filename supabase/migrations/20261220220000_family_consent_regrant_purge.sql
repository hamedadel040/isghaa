-- Isghaa — Migration 8: a fresh grant by a linked minor must
-- purge the previously shared summary (review 2026-12-20,
-- family/accounts/consent layer).
--
-- The hole this closes: migration 5's grant_progress_consent
-- resets guardian confirmation on every fresh grant ("re-consent
-- is a new act, and a linked minor needs confirmation again").
-- For a linked seat stating an under-18 age, that reset makes
-- the consent pending/inactive again — but the summary shared
-- under the earlier confirmed consent stayed in member_progress
-- and stayed visible to guardians, because the consent guard
-- trigger only runs on progress writes and the purge trigger
-- only runs on consent deletion. Sharing therefore continued
-- with no active consent until somebody happened to push or
-- revoke. The app reaches this path too: canGrantConsent stays
-- true for the seat holder while a consent is pending/active,
-- so re-tapping grant after confirmation hit exactly this.
--
-- Fix, fail-closed like every other consent-basis change: when
-- the fresh grant will be pending (linked seat, stated age
-- under 18), delete the shared summary in the same transaction.
-- It can be re-pushed only after a guardian confirms again.
-- Grants whose basis is immediately active (guardian-managed
-- seat, or linked seat with unstated/adult age) keep the
-- summary: the fresh grant itself authorizes it.
--
-- Nothing else changes: same RPC signature, same caller rules,
-- same generic error, no new tables/policies/triggers/grants.
-- The client already re-reads the snapshot after granting, so
-- the seat shows "pending confirmation" with no summary.
--
-- Honest limit: written and statically tested only; NOT
-- applied to any live project by this change (migrations 5-7
-- are also still unapplied live, so child sharing stays
-- fail-closed client-side until all are applied and the
-- real-user RLS test passes).

create or replace function public.grant_progress_consent(
  p_member_id uuid,
  p_consent_version int
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_member public.family_members%rowtype;
begin
  if v_uid is null then
    raise exception 'not authenticated';
  end if;
  if p_consent_version is null
     or p_consent_version not between 1 and 1000 then
    raise exception 'invalid consent version';
  end if;
  select m.* into v_member
  from public.family_members m
  where m.id = p_member_id
  for update;
  if not found or v_member.role <> 'child' then
    raise exception 'consent not allowed';
  end if;
  if v_member.profile_id is null then
    if v_member.age_years is not null and v_member.age_years >= 18 then
      raise exception 'consent not allowed';
    end if;
    if not private.is_family_guardian(v_member.family_id) then
      raise exception 'consent not allowed';
    end if;
  elsif v_member.profile_id <> v_uid then
    -- A guardian can never consent for a linked account.
    raise exception 'consent not allowed';
  end if;
  insert into public.family_progress_consents (
    member_id, scope, consent_version, granted_by, granted_at,
    guardian_confirmed_by, guardian_confirmed_at
  ) values (
    v_member.id, 'progress_summary', p_consent_version, v_uid,
    now(), null, null
  )
  on conflict (member_id) do update set
    scope = excluded.scope,
    consent_version = excluded.consent_version,
    granted_by = excluded.granted_by,
    granted_at = excluded.granted_at,
    guardian_confirmed_by = null,
    guardian_confirmed_at = null;
  if v_member.profile_id is not null
     and v_member.age_years is not null
     and v_member.age_years < 18 then
    -- The fresh grant above reset guardian confirmation, so
    -- consent is pending again: a summary shared under the
    -- earlier confirmed consent must not outlive it.
    delete from public.member_progress p
    where p.member_id = v_member.id;
  end if;
end;
$$;
revoke all on function public.grant_progress_consent(uuid, int)
  from public;
revoke all on function public.grant_progress_consent(uuid, int)
  from anon;
grant execute on function public.grant_progress_consent(uuid, int)
  to authenticated;
