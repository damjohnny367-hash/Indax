-- DEPRECATED: This file was the old Phone OTP implementation.
-- Do NOT run this script; it would replace the password-based worker function.
-- Use supabase/worker_password_login.sql for the current worker login model.

SELECT routine_name
FROM information_schema.routines
WHERE routine_schema = 'public'
  AND routine_name = 'worker_update_booking_status';
