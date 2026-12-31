-- DEPRECATED: This file contains the old Phone OTP / JWT phone policy model.
-- Do NOT run this script with the current password-based worker login.
-- Use supabase/worker_password_login.sql for the current auth_user_id policies.

SELECT tablename, policyname, roles, cmd
FROM pg_policies
WHERE schemaname = 'public'
  AND tablename IN ('workers', 'bookings')
ORDER BY tablename, policyname;
