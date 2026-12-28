-- ============================================================================
-- OBSOLETE LEGACY SCRIPT — DO NOT RUN.
-- The current application uses human-readable Booking Reference + mobile
-- verification, create_customer_booking(), and the current worker RPCs.
-- This file contains old UUID-only tracking functions and older worker status
-- logic. Running it can recreate insecure/obsolete RPC overloads or permissions.
-- Current Supabase project already has combined_final_setup.sql and subsequent
-- focused migrations installed. Use security_diagnostics.sql for read-only checks.
-- This file is retained for historical reference only.
-- ============================================================================

-- KAAM SAATHI: CONSOLIDATED DATABASE SETUP
-- For final release preparation only. Review before running.
-- This script is designed to be re-runnable on the current schema.
-- It does NOT create Auth users or modify admin_users membership.
-- Do not run deprecated worker_booking_status.sql or worker_login_security.sql.
--
-- Recommended: first run security_diagnostics.sql and save its results.
-- Then run this complete script once in Supabase SQL Editor.
-- The final SELECT statements provide basic verification.

-- =========================================================
-- 1. Booking assignment support
-- =========================================================
-- Kaam Saathi: worker assignment support
-- Run once in Supabase SQL Editor before uploading the updated website.
ALTER TABLE public.bookings
ADD COLUMN IF NOT EXISTS assigned_worker_id uuid
REFERENCES public.workers(id) ON DELETE SET NULL;


-- =========================================================
-- 2. Customer tracking (limited public lookup)
-- =========================================================
-- Kaam Saathi: secure customer booking tracking
-- Run this script once in Supabase SQL Editor.
-- Customers receive an unguessable UUID tracking ID. Only limited booking details
-- are returned; customer phone/details are never exposed by this function.

ALTER TABLE public.bookings
ADD COLUMN IF NOT EXISTS tracking_id uuid NOT NULL DEFAULT gen_random_uuid();

CREATE UNIQUE INDEX IF NOT EXISTS bookings_tracking_id_uidx
ON public.bookings (tracking_id);

CREATE OR REPLACE FUNCTION public.get_booking_tracking(p_tracking_id uuid)
RETURNS TABLE (
  booking_status text,
  service text,
  service_area text,
  preferred_time text,
  booking_created_at timestamptz,
  assigned_worker_name text,
  assigned_worker_skill text,
  assigned_worker_rate text
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT
    b.status::text,
    b.service::text,
    b.area::text,
    b.preferred_time::text,
    b.created_at,
    w.name::text,
    w.skill::text,
    w.rate::text
  FROM public.bookings AS b
  LEFT JOIN public.workers AS w
    ON w.id = b.assigned_worker_id
  WHERE b.tracking_id = p_tracking_id
  LIMIT 1;
$$;

REVOKE ALL ON FUNCTION public.get_booking_tracking(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_booking_tracking(uuid) TO anon, authenticated;

-- Quick verification: confirm the column and function exist.
SELECT column_name, data_type
FROM information_schema.columns
WHERE table_schema = 'public'
  AND table_name = 'bookings'
  AND column_name = 'tracking_id';

SELECT routine_name
FROM information_schema.routines
WHERE routine_schema = 'public'
  AND routine_name = 'get_booking_tracking';


-- =========================================================
-- 3. Worker password login, booking status and notifications
-- =========================================================
-- KAAM SAATHI: REMAINING DATABASE SETUP
-- Tracking SQL is already installed. This installs worker Auth mapping and status updates,
-- booking notifications, and customer/worker/admin notification read functions.
-- Safe to re-run: functions are replaced, table/index use IF NOT EXISTS,
-- and triggers are dropped before recreation.

ALTER TABLE public.workers ADD COLUMN IF NOT EXISTS auth_user_id uuid UNIQUE REFERENCES auth.users(id) ON DELETE SET NULL;

DROP POLICY IF EXISTS "Workers can view own profile" ON public.workers;
CREATE POLICY "Workers can view own profile" ON public.workers FOR SELECT TO authenticated USING (auth_user_id = auth.uid());

DROP POLICY IF EXISTS "Workers can view assigned bookings" ON public.bookings;
CREATE POLICY "Workers can view assigned bookings" ON public.bookings FOR SELECT TO authenticated USING (EXISTS (SELECT 1 FROM public.workers w WHERE w.id = bookings.assigned_worker_id AND w.auth_user_id = auth.uid() AND w.status = 'Approved'));

-- Kaam Saathi: worker may update only status of their own assigned bookings.
-- Run in Supabase SQL Editor for password-based worker login (no SMS OTP).

CREATE OR REPLACE FUNCTION public.worker_update_booking_status(p_booking_id uuid, p_new_status text)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_updated integer;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Login required'; END IF;
  IF p_new_status NOT IN ('In Progress', 'Completed') THEN RAISE EXCEPTION 'Invalid booking status'; END IF;

  UPDATE public.bookings AS b
  SET status = p_new_status
  WHERE b.id = p_booking_id
    AND b.assigned_worker_id IN (
      SELECT w.id FROM public.workers AS w
      WHERE w.auth_user_id = auth.uid()
        AND w.status = 'Approved'
    )
    AND COALESCE(b.status, '') IN ('Assigned', 'Accepted', 'In Progress');

  GET DIAGNOSTICS v_updated = ROW_COUNT;
  RETURN v_updated = 1;
END;
$$;

REVOKE ALL ON FUNCTION public.worker_update_booking_status(uuid, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.worker_update_booking_status(uuid, text) TO authenticated;



-- Kaam Saathi: in-app booking notifications (no SMS provider required).
-- Customers read updates with their private tracking UUID.
-- Workers read updates only for bookings currently assigned to their authenticated phone.

CREATE TABLE IF NOT EXISTS public.booking_notifications (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  booking_id uuid NOT NULL REFERENCES public.bookings(id) ON DELETE CASCADE,
  event_type text NOT NULL CHECK (event_type IN ('booking_created', 'worker_assigned', 'status_changed')),
  message text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS booking_notifications_booking_created_idx
ON public.booking_notifications (booking_id, created_at DESC);

ALTER TABLE public.booking_notifications ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.booking_notifications FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.log_booking_notification()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF TG_OP = 'INSERT' THEN
    INSERT INTO public.booking_notifications (booking_id, event_type, message)
    VALUES (NEW.id, 'booking_created', 'आपकी बुकिंग सफलतापूर्वक प्राप्त हुई।');
    RETURN NEW;
  END IF;

  IF NEW.assigned_worker_id IS DISTINCT FROM OLD.assigned_worker_id
     AND NEW.assigned_worker_id IS NOT NULL THEN
    INSERT INTO public.booking_notifications (booking_id, event_type, message)
    VALUES (NEW.id, 'worker_assigned', 'आपकी बुकिंग के लिए कारीगर Assign कर दिया गया है।');
  END IF;

  IF NEW.status IS DISTINCT FROM OLD.status THEN
    INSERT INTO public.booking_notifications (booking_id, event_type, message)
    VALUES (
      NEW.id,
      'status_changed',
      'आपकी बुकिंग का नया स्टेटस: ' || COALESCE(NEW.status::text, 'अपडेट हुआ')
    );
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS booking_notifications_after_insert ON public.bookings;
CREATE TRIGGER booking_notifications_after_insert
AFTER INSERT ON public.bookings
FOR EACH ROW EXECUTE FUNCTION public.log_booking_notification();

DROP TRIGGER IF EXISTS booking_notifications_after_update ON public.bookings;
CREATE TRIGGER booking_notifications_after_update
AFTER UPDATE OF status, assigned_worker_id ON public.bookings
FOR EACH ROW EXECUTE FUNCTION public.log_booking_notification();

CREATE OR REPLACE FUNCTION public.get_customer_booking_notifications(p_tracking_id uuid)
RETURNS TABLE (notification_message text, notification_created_at timestamptz)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT n.message, n.created_at
  FROM public.booking_notifications n
  JOIN public.bookings b ON b.id = n.booking_id
  WHERE b.tracking_id = p_tracking_id
  ORDER BY n.created_at DESC
  LIMIT 30;
$$;

CREATE OR REPLACE FUNCTION public.get_worker_booking_notifications()
RETURNS TABLE (
  notification_message text,
  service text,
  service_area text,
  notification_created_at timestamptz
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT n.message, b.service::text, b.area::text, n.created_at
  FROM public.booking_notifications n
  JOIN public.bookings b ON b.id = n.booking_id
  JOIN public.workers w ON w.id = b.assigned_worker_id
  WHERE w.auth_user_id = auth.uid()
    AND w.status = 'Approved'
  ORDER BY n.created_at DESC
  LIMIT 30;
$$;

REVOKE ALL ON FUNCTION public.get_customer_booking_notifications(uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.get_worker_booking_notifications() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.get_customer_booking_notifications(uuid) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.get_worker_booking_notifications() TO authenticated;

-- Admin notifications are intentionally kept on the existing admin_notifications table.
-- Do not replace get_admin_booking_notifications() here: admin.html expects the
-- admin_notifications_fix.sql result shape (notification_id, notification_message,
-- customer_name, customer_phone, service, service_area, event_type, notification_created_at).
-- Keep that existing RPC intact; booking_notifications is used for customer/worker updates.

-- Final verification: expected four functions.
SELECT routine_name
FROM information_schema.routines
WHERE routine_schema = 'public'
  AND routine_name IN (
    'worker_update_booking_status',
    'get_customer_booking_notifications',
    'get_worker_booking_notifications',
    'get_admin_booking_notifications'
  )
ORDER BY routine_name;


-- =========================================================
-- 4. Grant only the table operation needed for public registration
-- RLS policies below still validate every public INSERT.
GRANT INSERT ON TABLE public.bookings, public.workers TO anon, authenticated;

-- =========================================================
-- 5. Harden public INSERT policies
-- =========================================================
-- Kaam Saathi: public registration hardening
-- Run once in Supabase SQL Editor before public launch.
-- Public visitors may submit requests/applications, but cannot self-approve,
-- mark themselves available, or attach an Auth account to a worker profile.

DROP POLICY IF EXISTS "Public can submit bookings" ON public.bookings;
CREATE POLICY "Public can submit bookings"
ON public.bookings
FOR INSERT
TO anon, authenticated
WITH CHECK (
  COALESCE(status, 'Pending') = 'Pending'
  AND assigned_worker_id IS NULL
  AND tracking_id IS NOT NULL
);

DROP POLICY IF EXISTS "Public can register workers" ON public.workers;
CREATE POLICY "Public can register workers"
ON public.workers
FOR INSERT
TO anon, authenticated
WITH CHECK (
  COALESCE(status, 'Pending') = 'Pending'
  AND COALESCE(availability, 'Unavailable') = 'Unavailable'
  AND auth_user_id IS NULL
);

-- Confirm the two public INSERT policies now have restrictive checks.
SELECT tablename, policyname, roles, cmd, with_check
FROM pg_policies
WHERE schemaname = 'public'
  AND tablename IN ('bookings', 'workers')
  AND policyname IN ('Public can submit bookings', 'Public can register workers')
ORDER BY tablename, policyname;


-- =========================================================
-- 6. Restrict direct execution of trigger-only functions
-- =========================================================
-- These functions are invoked by database triggers, not by browser clients.
-- Revoking EXECUTE from client roles does not disable their attached triggers.

REVOKE ALL ON FUNCTION public.create_admin_notification() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.generate_booking_code() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.log_booking_notification() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.protect_new_worker() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.record_booking_status() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.sync_worker_availability() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.update_booking_timestamp() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.validate_worker_assignment() FROM PUBLIC, anon, authenticated;

-- =========================================================
-- 7. Final consolidated verification
-- =========================================================
SELECT table_name, column_name, data_type
FROM information_schema.columns
WHERE table_schema = 'public'
  AND (
    (table_name = 'bookings' AND column_name IN ('assigned_worker_id','tracking_id'))
    OR (table_name = 'workers' AND column_name = 'auth_user_id')
  )
ORDER BY table_name, column_name;

SELECT routine_name
FROM information_schema.routines
WHERE routine_schema = 'public'
  AND routine_name IN (
    'get_booking_tracking',
    'worker_update_booking_status',
    'get_customer_booking_notifications',
    'get_worker_booking_notifications',
    'get_admin_booking_notifications'
  )
ORDER BY routine_name;

SELECT tablename, policyname, roles, cmd, with_check
FROM pg_policies
WHERE schemaname = 'public'
  AND tablename IN ('bookings','workers')
ORDER BY tablename, policyname;
