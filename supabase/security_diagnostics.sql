-- Kaam Saathi: read-only Supabase security diagnostics
-- Safe to run in Supabase SQL Editor. This script does not change data, grants, or policies.

-- 1) Confirm whether the expected tables exist and whether RLS is enabled.
select
  n.nspname as schema_name,
  c.relname as table_name,
  c.relrowsecurity as rls_enabled,
  c.relforcerowsecurity as rls_forced
from pg_class c
join pg_namespace n on n.oid = c.relnamespace
where n.nspname = 'public'
  and c.relname in ('bookings', 'workers', 'admin_users')
  and c.relkind = 'r'
order by c.relname;

-- 2) List actual columns, types, nullability, and defaults.
select
  table_name,
  ordinal_position,
  column_name,
  data_type,
  is_nullable,
  column_default
from information_schema.columns
where table_schema = 'public'
  and table_name in ('bookings', 'workers', 'admin_users')
order by table_name, ordinal_position;

-- 3) List existing RLS policies. Review roles, commands, USING, and WITH CHECK.
select
  schemaname,
  tablename,
  policyname,
  permissive,
  roles,
  cmd,
  qual as using_expression,
  with_check
from pg_policies
where schemaname = 'public'
  and tablename in ('bookings', 'workers', 'admin_users')
order by tablename, policyname;

-- 4) List table-level privileges granted to API roles.
select
  table_name,
  grantee,
  privilege_type
from information_schema.role_table_grants
where table_schema = 'public'
  and table_name in ('bookings', 'workers', 'admin_users')
  and grantee in ('anon', 'authenticated', 'service_role')
order by table_name, grantee, privilege_type;
