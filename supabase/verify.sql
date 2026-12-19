-- Isghaa — read-only verification queries.
-- Run manually in the Supabase SQL editor AFTER applying the
-- migrations (see README.md). Every query is a SELECT; nothing here
-- changes data. Expected results are noted above each query.

-- 1) Every public table in this schema has RLS enabled.
--    Expected: 11 rows after migration 5 (10 after 4, 8 before it),
--    all true.
select c.relname as table_name, c.relrowsecurity as rls_enabled
from pg_class c
join pg_namespace n on n.oid = c.relnamespace
where n.nspname = 'public'
  and c.relkind = 'r'
  and c.relname in (
    'profiles', 'families', 'family_members', 'member_progress',
    'ayah_marks', 'reading_state', 'sync_tombstones', 'family_invites',
    'hifz_plan_state', 'stats_daily', 'family_progress_consents'
  )
order by c.relname;

-- 2) No policy is granted to anon or public, and none is permissive.
--    Expected: 0 rows.
select schemaname, tablename, policyname, roles, qual, with_check
from pg_policies
where schemaname = 'public'
  and (
    'anon' = any (roles)
    or 'public' = any (roles)
    or qual = 'true'
    or with_check = 'true'
  );

-- 3) Policy inventory for eyeballing against README's matrix.
--    Expected: 24 rows after migration 5 (23 after 4, 21 before it),
--    all {authenticated}.
select tablename, policyname, cmd, roles
from pg_policies
where schemaname = 'public'
order by tablename, policyname;

-- 4) anon holds no table privileges in public.
--    Expected: 0 rows.
select table_name, privilege_type
from information_schema.role_table_grants
where table_schema = 'public'
  and grantee = 'anon';

-- 5) The six RPCs exist and are security definer with a pinned
--    search_path. Expected: 6 rows after migration 5 (3 before it),
--    prosecdef = true, and proconfig
--    containing search_path= (empty).
select p.proname, p.prosecdef, p.proconfig
from pg_proc p
join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public'
  and p.proname in (
    'create_family', 'accept_family_invite', 'delete_my_account',
    'grant_progress_consent', 'confirm_progress_consent',
    'revoke_progress_consent'
  )
order by p.proname;

-- 6) anon cannot execute the RPCs.
--    Expected: 6 rows after migration 5 (3 before it),
--    all can_execute = false.
select p.proname,
       has_function_privilege('anon', p.oid, 'execute')
         as can_execute
from pg_proc p
join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public'
  and p.proname in (
    'create_family', 'accept_family_invite', 'delete_my_account',
    'grant_progress_consent', 'confirm_progress_consent',
    'revoke_progress_consent'
  )
order by p.proname;

-- 7) Foreign keys: everything cascades except the two documented
--    SET NULL links (families.created_by, member_progress.updated_by).
--    Expected: delete_rule = 'CASCADE' everywhere except those two.
select tc.table_name, kcu.column_name, rc.delete_rule
from information_schema.table_constraints tc
join information_schema.key_column_usage kcu
  on kcu.constraint_name = tc.constraint_name
 and kcu.table_schema = tc.table_schema
join information_schema.referential_constraints rc
  on rc.constraint_name = tc.constraint_name
 and rc.constraint_schema = tc.table_schema
where tc.constraint_type = 'FOREIGN KEY'
  and tc.table_schema = 'public'
order by tc.table_name, kcu.column_name;
