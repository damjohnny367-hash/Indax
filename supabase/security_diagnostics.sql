-- Kaam Saathi: read-only security and setup diagnostics
-- Safe to run in Supabase SQL Editor. This script makes NO database changes.
-- Review results before final deployment.

-- 1) RLS status for relevant tables.
SELECT n.nspname AS schema_name, c.relname AS table_name,
       c.relrowsecurity AS rls_enabled, c.relforcerowsecurity AS rls_forced
FROM pg_class c
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'public'
  AND c.relname IN ('bookings','workers','admin_users','booking_notifications','booking_assignments')
  AND c.relkind = 'r'
ORDER BY c.relname;

-- 2) Relevant columns and defaults.
SELECT table_name, ordinal_position, column_name, data_type,
       is_nullable, column_default
FROM information_schema.columns
WHERE table_schema = 'public'
  AND table_name IN ('bookings','workers','admin_users','booking_notifications')
ORDER BY table_name, ordinal_position;

-- 3) ALL policies on the relevant tables. Multiple permissive policies for
-- the same command are OR-combined; check for unexpected public INSERT paths.
SELECT schemaname, tablename, policyname, permissive, roles, cmd,
       qual AS using_expression, with_check
FROM pg_policies
WHERE schemaname = 'public'
  AND tablename IN ('bookings','workers','admin_users','booking_notifications')
ORDER BY tablename, cmd, policyname;

-- 4) Table privileges for API roles.
SELECT table_name, grantee, privilege_type
FROM information_schema.role_table_grants
WHERE table_schema = 'public'
  AND table_name IN ('bookings','workers','admin_users','booking_notifications')
  AND grantee IN ('anon','authenticated','service_role')
ORDER BY table_name, grantee, privilege_type;

-- 5) Required RPC existence, signatures, SECURITY DEFINER and EXECUTE grants.
SELECT p.proname AS function_name,
       pg_get_function_identity_arguments(p.oid) AS arguments,
       p.prosecdef AS security_definer,
       has_function_privilege('anon', p.oid, 'EXECUTE') AS anon_can_execute,
       has_function_privilege('authenticated', p.oid, 'EXECUTE') AS authenticated_can_execute,
       EXISTS (
         SELECT 1
         FROM aclexplode(COALESCE(p.proacl, acldefault('f', p.proowner))) acl
         WHERE acl.grantee = 0 AND acl.privilege_type = 'EXECUTE'
       ) AS public_role_can_execute
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'public'
  AND p.proname IN (
    'get_booking_tracking',
    'get_customer_booking_notifications',
    'get_worker_booking_notifications',
    'get_admin_booking_notifications',
    'worker_update_booking_status',
    'admin_assign_worker_to_booking',
    'admin_update_booking_status',
    'get_worker_assigned_bookings',
    'create_customer_booking'
  )
ORDER BY p.proname;

-- 6) Expected notification triggers.
SELECT trigger_name, event_manipulation, event_object_table,
       action_timing, action_statement
FROM information_schema.triggers
WHERE trigger_schema = 'public'
  AND event_object_table = 'bookings'
  AND trigger_name IN (
    'booking_notifications_after_insert',
    'booking_notifications_after_update'
  )
ORDER BY trigger_name, event_manipulation;

-- 7) Tracking and worker-link indexes / constraints.
SELECT tablename, indexname, indexdef
FROM pg_indexes
WHERE schemaname = 'public'
  AND tablename IN ('bookings','workers','booking_notifications')
ORDER BY tablename, indexname;

-- IMPORTANT: This report is diagnostic only. Do not assume security is correct
-- until the returned policy expressions and grants have been reviewed.