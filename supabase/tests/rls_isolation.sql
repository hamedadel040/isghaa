-- Isghaa — RLS user-isolation test for a STAGING database.
--
-- Run ONLY on staging, AFTER staging_apply.py --apply + --verify pass:
--   psql -X -v ON_ERROR_STOP=1 -f supabase/tests/rls_isolation.sql
-- (connection via PG* environment; never put a password on the
-- command line). NEVER run on production: it creates fake auth users
-- inside one transaction and always ends in ROLLBACK, so nothing
-- persists — but production is still not a test bench.
--
-- It impersonates Supabase API roles the way PostgREST does
-- (SET LOCAL ROLE + request.jwt.claim.sub, which auth.uid() reads)
-- and asserts: guardian/child/outsider/anon visibility, invite-only
-- linking, consent-before-child-progress (migrations 5+9),
-- guardian-controlled points, owner-only ayah_marks,
-- last-guardian protection, invite/family-timestamp
-- immutability (migrations 9+11), progress timestamp
-- normalization (migration 11), and full account deletion.
-- Any failed assertion raises 'ISOLATION FAIL: ...' and, with
-- ON_ERROR_STOP, aborts before the ROLLBACK line — the transaction
-- then rolls back on disconnect, leaving no residue either way.
--
-- Limit: inserting minimal rows into auth.users assumes the current
-- Supabase auth schema defaults (instance_id/aud/role/tokens). If a
-- future auth schema adds NOT NULL columns, this seed insert is the
-- one place to adjust; the assertions below are schema-stable.
-- This file has not been executed against a live project yet.

begin;
set local lock_timeout = '10s';
set local statement_timeout = '120s';

create temp table isghaa_test_ctx (k text primary key, v text);
grant all on isghaa_test_ctx to authenticated;

create function pg_temp.t_assert(cond boolean, msg text)
returns void language plpgsql as $$
begin
  if cond is not true then
    raise exception 'ISOLATION FAIL: %', msg;
  end if;
  raise notice 'ok: %', msg;
end $$;

create function pg_temp.t_expect_error(stmt text, msg text)
returns void language plpgsql as $$
begin
  execute stmt;
  raise exception 'ISOLATION FAIL (expected error, got success): %', msg;
exception when others then
  if sqlerrm like 'ISOLATION FAIL%' then
    raise;
  end if;
  raise notice 'ok (rejected as expected): %', msg;
end $$;

grant execute on function pg_temp.t_assert(boolean, text)
  to authenticated, anon;
grant execute on function pg_temp.t_expect_error(text, text)
  to authenticated, anon;

-- Seed three fake accounts; the signup trigger must create profiles.
insert into auth.users (id, email, raw_user_meta_data) values
  ('a1111111-1111-4111-8111-111111111111',
   'staging-a@example.invalid',
   '{"display_name":"ولي الاختبار","locale":"ar"}'::jsonb),
  ('b2222222-2222-4222-8222-222222222222',
   'staging-b@example.invalid',
   '{"display_name":"ابن مرتبط","locale":"ar"}'::jsonb),
  ('c3333333-3333-4333-8333-333333333333',
   'staging-c@example.invalid',
   '{"display_name":"غريب","locale":"ar"}'::jsonb);

select pg_temp.t_assert(
  (select count(*) from public.profiles
   where id in ('a1111111-1111-4111-8111-111111111111',
                'b2222222-2222-4222-8222-222222222222',
                'c3333333-3333-4333-8333-333333333333')) = 3,
  'signup trigger created all three profiles');

-- ===== A (guardian): create family, managed child, invite, mark ====
set local role authenticated;
set local request.jwt.claim.sub =
  'a1111111-1111-4111-8111-111111111111';
set local request.jwt.claims =
  '{"sub":"a1111111-1111-4111-8111-111111111111",'
  '"role":"authenticated"}';

insert into isghaa_test_ctx
select 'family_id',
       public.create_family('عائلة اختبار العزل', 'ولي الاختبار')::text;

do $$
declare v_family uuid := (select v::uuid from isghaa_test_ctx
                          where k = 'family_id');
        v_child uuid;
begin
  insert into public.family_members
    (family_id, profile_id, role, display_name)
  values (v_family, null, 'child', 'طفل بلا حساب')
  returning id into v_child;
  insert into isghaa_test_ctx values ('child_id', v_child::text);
  -- No summary without consent, even for a guardian-managed
  -- child (migration 5 guard, restored by migration 9: the
  -- definer-function current_user check never fired).
  perform pg_temp.t_expect_error(
    format('insert into public.member_progress '
           '(member_id, memorized_ayahs) values (%L, 1)', v_child),
    'child progress without consent rejected');
  -- Linking is invite-only: a guardian cannot attach an
  -- arbitrary account to a seat by direct UPDATE.
  perform pg_temp.t_expect_error(
    format('update public.family_members '
           'set profile_id = '
           '''c3333333-3333-4333-8333-333333333333'' '
           'where id = %L', v_child),
    'guardian cannot attach an account without an invite');
  perform public.grant_progress_consent(v_child, 1);
  -- Guardian may set points/target for a managed child.
  insert into public.member_progress
    (member_id, memorized_ayahs, wird_target_ayahs, points)
  values (v_child, 20, 10, 100);
  -- Invite for B: only the hash is stored.
  insert into public.family_invites
    (family_id, code_hash, role, created_by, expires_at)
  values (v_family,
          encode(sha256(convert_to(
            'staging-isolation-test-code-0001', 'UTF8')), 'hex'),
          'child', 'a1111111-1111-4111-8111-111111111111',
          now() + interval '1 day');
  insert into public.ayah_marks (owner_id, surah, ayah, kind)
  values ('a1111111-1111-4111-8111-111111111111', 2, 255, 'memorized');
  perform pg_temp.t_assert(
    (select count(*) from public.family_members
     where family_id = v_family) = 2,
    'guardian sees own seat + managed child');
end $$;

-- ===== C (outsider): sees nothing, cannot write for others =========
set local request.jwt.claim.sub =
  'c3333333-3333-4333-8333-333333333333';
set local request.jwt.claims =
  '{"sub":"c3333333-3333-4333-8333-333333333333",'
  '"role":"authenticated"}';

do $$
declare v_family uuid := (select v::uuid from isghaa_test_ctx
                          where k = 'family_id');
begin
  perform pg_temp.t_assert(
    (select count(*) from public.families where id = v_family) = 0,
    'outsider cannot see the family');
  perform pg_temp.t_assert(
    (select count(*) from public.family_members) = 0,
    'outsider cannot see any member seats');
  perform pg_temp.t_assert(
    (select count(*) from public.member_progress) = 0,
    'outsider cannot see any progress');
  perform pg_temp.t_assert(
    (select count(*) from public.ayah_marks) = 0,
    'outsider cannot see ayah marks');
  perform pg_temp.t_assert(
    (select count(*) from public.profiles) = 1,
    'outsider sees only own profile');
  perform pg_temp.t_expect_error(
    'insert into public.ayah_marks (owner_id, surah, ayah, kind) '
    'values (''a1111111-1111-4111-8111-111111111111'', 2, 255, '
    '''bookmark'')',
    'outsider cannot write a mark owned by A');
  perform pg_temp.t_expect_error(
    'select public.accept_family_invite(''wrong-code-wrong-code'')',
    'wrong invite code rejected with the generic error');
  perform pg_temp.t_expect_error(
    'insert into public.families (name, created_by) values '
    '(''عائلة مباشرة'', '
    '''c3333333-3333-4333-8333-333333333333'')',
    'direct family insert denied (create_family RPC only)');
end $$;

-- ===== B (linked child): invite, own seat only, points guarded =====
set local request.jwt.claim.sub =
  'b2222222-2222-4222-8222-222222222222';
set local request.jwt.claims =
  '{"sub":"b2222222-2222-4222-8222-222222222222",'
  '"role":"authenticated"}';

insert into isghaa_test_ctx
select 'b_member_id',
       public.accept_family_invite(
         'staging-isolation-test-code-0001', 'ابن مرتبط')::text;

do $$
declare v_family uuid := (select v::uuid from isghaa_test_ctx
                          where k = 'family_id');
        v_child  uuid := (select v::uuid from isghaa_test_ctx
                          where k = 'child_id');
        v_b      uuid := (select v::uuid from isghaa_test_ctx
                          where k = 'b_member_id');
        v_rows   int;
begin
  perform pg_temp.t_assert(
    (select count(*) from public.families where id = v_family) = 1,
    'linked child sees the family row');
  perform pg_temp.t_assert(
    (select count(*) from public.family_members
     where id = v_child) = 0,
    'linked child cannot enumerate the sibling seat');
  perform pg_temp.t_assert(
    (select count(*) from public.member_progress
     where member_id = v_child) = 0,
    'linked child cannot see sibling progress');
  perform pg_temp.t_assert(
    (select count(*) from public.family_invites) = 0,
    'linked child cannot see invites');
  perform pg_temp.t_assert(
    (select count(*) from public.ayah_marks
     where owner_id = 'a1111111-1111-4111-8111-111111111111') = 0,
    'linked child cannot see guardian ayah marks');
  perform pg_temp.t_assert(
    (select count(*) from public.profiles
     where id = 'a1111111-1111-4111-8111-111111111111') = 0,
    'linked child cannot see guardian profile');

  -- Own progress only after own consent grant (migration 5):
  -- joining by invite is not consent to share.
  perform pg_temp.t_expect_error(
    format('insert into public.member_progress '
           '(member_id, memorized_ayahs) values (%L, 1)', v_b),
    'linked child progress without consent rejected');
  perform public.grant_progress_consent(v_b, 1);
  -- Self-report counts, never points/target.
  insert into public.member_progress (member_id, memorized_ayahs)
  values (v_b, 5);
  update public.member_progress set memorized_ayahs = 6
  where member_id = v_b;
  perform pg_temp.t_expect_error(
    format('update public.member_progress set points = 999 '
           'where member_id = %L', v_b),
    'linked child cannot inflate own points');
  perform pg_temp.t_expect_error(
    format('update public.member_progress '
           'set wird_target_ayahs = 1 where member_id = %L', v_b),
    'linked child cannot change own wird target');
  perform pg_temp.t_expect_error(
    'select public.accept_family_invite('
    '''staging-isolation-test-code-0001'')',
    'consumed invite cannot be redeemed twice');

  -- Guardian-only writes affect zero rows for a child (RLS), and
  -- attaching another account to a seat is impossible.
  update public.families set name = 'اسم مخترق' where id = v_family;
  get diagnostics v_rows = row_count;
  perform pg_temp.t_assert(v_rows = 0,
    'linked child cannot rename the family');
  update public.family_members
  set profile_id = 'c3333333-3333-4333-8333-333333333333'
  where id = v_child;
  get diagnostics v_rows = row_count;
  perform pg_temp.t_assert(v_rows = 0,
    'linked child cannot attach an account to a sibling seat');

  insert into public.ayah_marks (owner_id, surah, ayah, kind)
  values ('b2222222-2222-4222-8222-222222222222', 2, 256, 'memorized');
end $$;

-- ===== A again: full family view, but not B's private marks ========
set local request.jwt.claim.sub =
  'a1111111-1111-4111-8111-111111111111';
set local request.jwt.claims =
  '{"sub":"a1111111-1111-4111-8111-111111111111",'
  '"role":"authenticated"}';

do $$
declare v_family uuid := (select v::uuid from isghaa_test_ctx
                          where k = 'family_id');
        v_b      uuid := (select v::uuid from isghaa_test_ctx
                          where k = 'b_member_id');
begin
  perform pg_temp.t_assert(
    (select count(*) from public.family_members
     where family_id = v_family) = 3,
    'guardian sees all three seats');
  perform pg_temp.t_assert(
    (select count(*) from public.member_progress
     where member_id = v_b) = 1,
    'guardian sees linked child progress summary');
  perform pg_temp.t_assert(
    (select count(*) from public.ayah_marks
     where owner_id = 'b2222222-2222-4222-8222-222222222222') = 0,
    'guardian cannot see linked child ayah marks');
  update public.member_progress set points = 50 where member_id = v_b;
  perform pg_temp.t_assert(
    (select points from public.member_progress
     where member_id = v_b) = 50,
    'guardian can set child points');
  perform pg_temp.t_expect_error(
    'delete from public.family_members where profile_id = '
    '''a1111111-1111-4111-8111-111111111111''',
    'last guardian cannot remove own seat directly');
  -- Invite rows are immutable through the API (migration 9):
  -- the consumed invite cannot be resurrected by resetting
  -- uses, and the family creator cannot be reattributed.
  perform pg_temp.t_expect_error(
    format('update public.family_invites set uses = 0 '
           'where family_id = %L', v_family),
    'consumed invite cannot be reset by direct update');
  perform pg_temp.t_expect_error(
    format('update public.families '
           'set created_by = '
           '''b2222222-2222-4222-8222-222222222222'' '
           'where id = %L', v_family),
    'family creator cannot change by direct update');
  -- Migration 11: creation time is likewise immutable, and a
  -- forged future progress timestamp is normalized to the
  -- server clock instead of poisoning the family snapshot.
  perform pg_temp.t_expect_error(
    format('update public.families '
           'set created_at = ''9999-01-01+00'' '
           'where id = %L', v_family),
    'family creation time cannot change by direct update');
  update public.member_progress
     set client_updated_at = '9999-01-01+00'
   where member_id = v_b;
  perform pg_temp.t_assert(
    (select client_updated_at from public.member_progress
     where member_id = v_b) <= now() + interval '5 minutes',
    'future progress client timestamp normalized to server clock');
end $$;

-- ===== anon: no table access at all =================================
set local role anon;
set local request.jwt.claim.sub = '';
set local request.jwt.claims = '{"role":"anon"}';

select pg_temp.t_expect_error(
  'select count(*) from public.profiles',
  'anon has no SELECT on profiles');
select pg_temp.t_expect_error(
  'select public.create_family(''عائلة مجهولة'')',
  'anon cannot execute create_family');

-- ===== C deletes own account; A/B/family survive ====================
set local role authenticated;
set local request.jwt.claim.sub =
  'c3333333-3333-4333-8333-333333333333';
set local request.jwt.claims =
  '{"sub":"c3333333-3333-4333-8333-333333333333",'
  '"role":"authenticated"}';

select public.delete_my_account();

reset role;

select pg_temp.t_assert(
  not exists (select 1 from auth.users
              where id = 'c3333333-3333-4333-8333-333333333333')
  and not exists (select 1 from public.profiles
              where id = 'c3333333-3333-4333-8333-333333333333'),
  'delete_my_account removed auth user + profile');
select pg_temp.t_assert(
  (select count(*) from public.profiles
   where id in ('a1111111-1111-4111-8111-111111111111',
                'b2222222-2222-4222-8222-222222222222')) = 2
  and exists (select 1 from public.families f
              join isghaa_test_ctx c
                on c.k = 'family_id' and f.id = c.v::uuid),
  'other accounts and the family survive C deletion');

-- Nothing above persists.
rollback;
