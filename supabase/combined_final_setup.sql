-- OBSOLETE / DO NOT RUN.
-- This historical combined script has stale UUID notification RPCs and a malformed
-- customer-booking function section. It is retained for audit history only.
-- The current live database has already been configured through the verified,
-- individually applied migrations. Do not execute this file or use it for a fresh setup.

-- KAAM SAATHI — COMBINED FINAL DATABASE SETUP
-- Review the complete script before running it in Supabase SQL Editor.
-- Run order: base worker/notification setup, secure admin assignment, availability guard,
-- worker completion sync, then customer reference/tracking functions.
-- Designed to be re-runnable. It does not delete booking or worker data.


-- SECTION 1: Worker auth mapping, booking notifications, notification read functions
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
  v_worker_id uuid;
  v_booking_worker_id uuid;
  v_updated integer;
  v_assignment_updated integer;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Login required';
  END IF;

  IF p_new_status IS NULL
     OR p_new_status NOT IN ('In Progress', 'Completed') THEN
    RAISE EXCEPTION 'Invalid booking status';
  END IF;

  -- Use the same lock order as admin_assign_worker_to_booking:
  -- lock the booking first, then the worker, to reduce deadlock risk.
  SELECT b.assigned_worker_id
  INTO v_booking_worker_id
  FROM public.bookings b
  WHERE b.id = p_booking_id
  FOR UPDATE;

  IF NOT FOUND OR v_booking_worker_id IS NULL THEN
    RAISE EXCEPTION 'Booking not found or no worker assigned';
  END IF;

  SELECT w.id
  INTO v_worker_id
  FROM public.workers w
  WHERE w.id = v_booking_worker_id
    AND w.auth_user_id = auth.uid()
    AND w.status = 'Approved'
  FOR UPDATE OF w;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'This booking is not assigned to your approved worker account';
  END IF;
  
  UPDATE public.bookings
  SET status = p_new_status
  WHERE id = p_booking_id
    AND assigned_worker_id = v_worker_id
    AND COALESCE(status, '') IN ('Assigned', 'Accepted', 'In Progress');

  GET DIAGNOSTICS v_updated = ROW_COUNT;
  IF v_updated <> 1 THEN
    RETURN false;
  END IF;

  IF p_new_status = 'Completed' THEN
    UPDATE public.booking_assignments
    SET assignment_status = 'Completed'
    WHERE booking_id = p_booking_id
      AND worker_id = v_worker_id
      AND assignment_status = 'Assigned';

    GET DIAGNOSTICS v_assignment_updated = ROW_COUNT;
    IF v_assignment_updated <> 1 THEN
      RAISE EXCEPTION 'Active assignment record not found; ask Admin to verify this booking assignment';
    END IF;
  END IF;

  RETURN true;
END;
$$;

REVOKE ALL ON FUNCTION public.worker_update_booking_status(uuid, text) FROM PUBLIC;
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
REVOKE ALL ON FUNCTION public.get_worker_booking_notifications() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_customer_booking_notifications(uuid) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.get_worker_booking_notifications() TO authenticated;

-- Admin-only notification history. The function checks the signed-in user's admin_users row.
-- Drop only this function because its OUT/RETURNS TABLE row type changed.
-- It is recreated immediately below with the current return columns.
DROP FUNCTION IF EXISTS public.get_admin_booking_notifications();

CREATE OR REPLACE FUNCTION public.get_admin_booking_notifications()
RETURNS TABLE (
  notification_id bigint,
  booking_id uuid,
  customer_name text,
  customer_phone text,
  service text,
  service_area text,
  event_type text,
  notification_message text,
  notification_created_at timestamptz
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.admin_users a WHERE a.user_id = auth.uid()
  ) THEN
    RAISE EXCEPTION 'Admin access required';
  END IF;

  RETURN QUERY
  SELECT n.id, b.id, b.customer_name::text, b.phone::text,
         b.service::text, b.area::text, n.event_type,
         n.message, n.created_at
  FROM public.booking_notifications n
  JOIN public.bookings b ON b.id = n.booking_id
  ORDER BY n.created_at DESC
  LIMIT 100;
END;
$$;

REVOKE ALL ON FUNCTION public.get_admin_booking_notifications() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_admin_booking_notifications() TO authenticated;



-- Final verification: expected four functions.
SELECT routine_name
FROM information_schema.routines
WHERE routine_schema = 'public'
  AND routine_name IN (
    'worker_update_booking_status',
    'get_customer_booking_notifications',
    'get_worker_booking_notifications',
    'get_worker_assigned_bookings',
    'get_admin_booking_notifications'
  )
ORDER BY routine_name;


-- SECTION 2: Secure admin worker assignment RPC
-- Kaam Saathi: secure, atomic admin worker assignment
-- Run this migration in Supabase SQL Editor before using the updated admin.html.
-- Creates/re-activates the assignment row and updates the booking atomically.

CREATE OR REPLACE FUNCTION public.admin_assign_worker_to_booking(
  p_booking_id uuid,
  p_worker_id uuid
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $function$
DECLARE
  v_worker_status text;
  v_worker_availability text;
  v_worker_rate text;
  v_current_worker_id uuid;
  v_booking_status text;
BEGIN
  IF auth.uid() IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.admin_users a WHERE a.user_id = auth.uid()
  ) THEN
    RAISE EXCEPTION 'Admin access required';
  END IF;

  SELECT b.assigned_worker_id, b.status
  INTO v_current_worker_id, v_booking_status
  FROM public.bookings b
  WHERE b.id = p_booking_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Booking not found';
  END IF;

  IF v_booking_status IN ('Completed', 'Rejected') THEN
    RAISE EXCEPTION 'Cannot assign a worker to a completed or rejected booking';
  END IF;

  SELECT w.status, w.availability, w.rate
  INTO v_worker_status, v_worker_availability, v_worker_rate
  FROM public.workers w
  WHERE w.id = p_worker_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Worker not found';
  END IF;

  IF v_current_worker_id = p_worker_id AND EXISTS (
    SELECT 1 FROM public.booking_assignments a
    WHERE a.booking_id = p_booking_id
      AND a.worker_id = p_worker_id
      AND a.assignment_status = 'Assigned'
  ) THEN
    RETURN true;
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.booking_assignments a
    WHERE a.booking_id = p_booking_id
      AND a.worker_id = p_worker_id
      AND a.assignment_status = 'Completed'
  ) THEN
    RAISE EXCEPTION 'This worker has already completed this booking';
  END IF;

  IF v_worker_status IS DISTINCT FROM 'Approved'
     OR v_worker_availability IS DISTINCT FROM 'Available' THEN
    RAISE EXCEPTION 'Worker must be approved and available';
  END IF;

  UPDATE public.booking_assignments
  SET assignment_status = 'Cancelled'
  WHERE booking_id = p_booking_id
    AND assignment_status = 'Assigned'
    AND worker_id <> p_worker_id;

  INSERT INTO public.booking_assignments (
    booking_id, worker_id, assigned_rate, assignment_status, assigned_by
  )
  VALUES (
    p_booking_id, p_worker_id, v_worker_rate, 'Assigned', auth.uid()
  )
  ON CONFLICT (booking_id, worker_id)
  DO UPDATE SET
    assigned_rate = EXCLUDED.assigned_rate,
    assignment_status = 'Assigned',
    assigned_at = now(),
    assigned_by = EXCLUDED.assigned_by;

  UPDATE public.bookings
  SET assigned_worker_id = p_worker_id,
      status = 'Assigned'
  WHERE id = p_booking_id;

  RETURN true;
END;
$function$;

REVOKE ALL ON FUNCTION public.admin_assign_worker_to_booking(uuid, uuid)
FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_assign_worker_to_booking(uuid, uuid)
TO authenticated;

-- Verify function registration and execution grants.
SELECT
  p.proname AS function_name,
  p.prosecdef AS security_definer,
  p.proacl AS permissions
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'public'
  AND p.proname = 'admin_assign_worker_to_booking';


-- SECTION 3: Worker availability guard
-- Kaam Saathi: prevent invalid worker availability states.
-- Safe to re-run. Does not change existing rows.

CREATE OR REPLACE FUNCTION public.guard_worker_availability_update()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $function$
BEGIN
  -- A non-approved worker must never remain Available.
  IF NEW.status IS DISTINCT FROM 'Approved' THEN
    NEW.availability := 'Unavailable';
    RETURN NEW;
  END IF;

  -- An approved worker with an active assignment must not be made Available.
  IF NEW.availability = 'Available'
     AND EXISTS (
       SELECT 1
       FROM public.booking_assignments a
       WHERE a.worker_id = NEW.id
         AND a.assignment_status = 'Assigned'
     ) THEN
    RAISE EXCEPTION 'Worker has an active assignment and cannot be marked Available';
  END IF;

  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS guard_worker_availability_before_update ON public.workers;
CREATE TRIGGER guard_worker_availability_before_update
BEFORE UPDATE OF availability, status ON public.workers
FOR EACH ROW
EXECUTE FUNCTION public.guard_worker_availability_update();

-- Verify trigger installation.
SELECT
  t.tgname AS trigger_name,
  t.tgenabled AS enabled
FROM pg_trigger t
JOIN pg_class c ON c.oid = t.tgrelid
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'public'
  AND c.relname = 'workers'
  AND t.tgname = 'guard_worker_availability_before_update'
  AND NOT t.tgisinternal;


-- SECTION 4: Worker completion and availability sync
-- Kaam Saathi: keep booking_assignments and worker availability in sync
-- when a worker completes an assigned booking.
-- Safe to re-run: replaces the worker status RPC.

CREATE OR REPLACE FUNCTION public.worker_update_booking_status(
  p_booking_id uuid,
  p_new_status text
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $function$
DECLARE
  v_worker_id uuid;
  v_booking_worker_id uuid;
  v_updated integer;
  v_assignment_updated integer;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Login required';
  END IF;

  IF p_new_status IS NULL
     OR p_new_status NOT IN ('In Progress', 'Completed') THEN
    RAISE EXCEPTION 'Invalid booking status';
  END IF;

  -- Use the same lock order as admin_assign_worker_to_booking:
  -- lock the booking first, then the worker, to reduce deadlock risk.
  SELECT b.assigned_worker_id
  INTO v_booking_worker_id
  FROM public.bookings b
  WHERE b.id = p_booking_id
  FOR UPDATE;

  IF NOT FOUND OR v_booking_worker_id IS NULL THEN
    RAISE EXCEPTION 'Booking not found or no worker assigned';
  END IF;

  SELECT w.id
  INTO v_worker_id
  FROM public.workers w
  WHERE w.id = v_booking_worker_id
    AND w.auth_user_id = auth.uid()
    AND w.status = 'Approved'
  FOR UPDATE OF w;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'This booking is not assigned to your approved worker account';
  END IF;

  UPDATE public.bookings b
  SET status = p_new_status
  WHERE b.id = p_booking_id
    AND b.assigned_worker_id = v_worker_id
    AND COALESCE(b.status, '') IN ('Assigned', 'Accepted', 'In Progress');

  GET DIAGNOSTICS v_updated = ROW_COUNT;

  IF v_updated <> 1 THEN
    RETURN false;
  END IF;

  IF p_new_status = 'Completed' THEN
    UPDATE public.booking_assignments a
    SET assignment_status = 'Completed'
    WHERE a.booking_id = p_booking_id
      AND a.worker_id = v_worker_id
      AND a.assignment_status = 'Assigned';

    GET DIAGNOSTICS v_assignment_updated = ROW_COUNT;

    IF v_assignment_updated <> 1 THEN
      RAISE EXCEPTION 'Active assignment record not found; ask Admin to verify this booking assignment';
    END IF;
  END IF;

  RETURN true;
END;
$function$;

REVOKE ALL ON FUNCTION public.worker_update_booking_status(uuid, text)
FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.worker_update_booking_status(uuid, text)
TO authenticated;

-- Verify function registration and execution grants.
SELECT
  p.proname AS function_name,
  p.prosecdef AS security_definer,
  p.proacl AS permissions
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'public'
  AND p.proname = 'worker_update_booking_status';


-- SECTION 5: Customer reference number, tracking and notifications
-- Kaam Saathi: customer-friendly booking reference and secure tracking.
-- Run once in Supabase SQL Editor. Safe to re-run.

ALTER TABLE public.bookings
  ADD COLUMN IF NOT EXISTS booking_code text,
  ADD COLUMN IF NOT EXISTS tracking_id uuid NOT NULL DEFAULT gen_random_uuid();

-- Backfill existing bookings that do not yet have a human-readable reference.
UPDATE public.bookings
SET booking_code = 'KS-' || to_char(created_at, 'YYMMDD') || '-' ||
                   upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 6))
WHERE booking_code IS NULL OR btrim(booking_code) = '';

CREATE UNIQUE INDEX IF NOT EXISTS bookings_booking_code_uidx
  ON public.bookings (booking_code);

CREATE UNIQUE INDEX IF NOT EXISTS bookings_tracking_id_uidx
  ON public.bookings (tracking_id);

CREATE OR REPLACE FUNCTION public.set_booking_reference_code()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public
AS $$
BEGIN
  IF NEW.booking_code IS NULL OR btrim(NEW.booking_code) = '' THEN
    NEW.booking_code := 'KS-' || to_char(now(), 'YYMMDD') || '-' ||
                        upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 6));
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS bookings_set_reference_code ON public.bookings;
CREATE TRIGGER bookings_set_reference_code
BEFORE INSERT ON public.bookings
FOR EACH ROW
EXECUTE FUNCTION public.set_booking_reference_code();

-- Customer must provide BOTH the reference number and the booking mobile number.
-- Only limited booking information is returned; customer name, phone and details are not exposed.
CREATE OR REPLACE FUNCTION public.get_booking_tracking(
  p_booking_code text,
  p_phone text
)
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
    COALESCE(active_assignment.assigned_rate, w.rate)::text
  FROM public.bookings AS b
  LEFT JOIN LATERAL (
    SELECT a.worker_id, a.assigned_rate
    FROM public.booking_assignments AS a
    WHERE a.booking_id = b.id
      AND a.assignment_status IN ('Assigned', 'Completed')
    ORDER BY a.assigned_at DESC
    LIMIT 1
  ) AS active_assignment ON true
  LEFT JOIN public.workers AS w ON w.id = active_assignment.worker_id
  WHERE upper(b.booking_code) = upper(btrim(p_booking_code))
    AND right(regexp_replace(coalesce(b.phone, ''), '[^0-9]', '', 'g'), 10)
        = right(regexp_replace(coalesce(p_phone, ''), '[^0-9]', '', 'g'), 10)
  LIMIT 1;
$$;

CREATE OR REPLACE FUNCTION public.get_customer_booking_notifications(
  p_booking_code text,
  p_phone text
)
RETURNS TABLE (
  notification_message text,
  notification_created_at timestamptz
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT n.message, n.created_at
  FROM public.booking_notifications n
  JOIN public.bookings b ON b.id = n.booking_id
  WHERE upper(b.booking_code) = upper(btrim(p_booking_code))
    AND right(regexp_replace(coalesce(b.phone, ''), '[^0-9]', '', 'g'), 10)
        = right(regexp_replace(coalesce(p_phone, ''), '[^0-9]', '', 'g'), 10)
  ORDER BY n.created_at DESC
  LIMIT 30;
$$;

REVOKE ALL ON FUNCTION public.get_booking_tracking(text, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.get_customer_booking_notifications(text, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_booking_tracking(text, text) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.get_customer_booking_notifications(text, text) TO anon, authenticated;

-- Keep the existing UUID-based functions during the transition so the currently deployed
-- website continues to work until the final Netlify deployment.

SELECT column_name, data_type
FROM information_schema.columns
WHERE table_schema = 'public'
  AND table_name = 'bookings'
  AND column_name IN ('booking_code', 'tracking_id')
ORDER BY column_name;

SELECT routine_name, specific_name
FROM information_schema.routines
WHERE routine_schema = 'public'
  AND routine_name IN ('get_booking_tracking', 'get_customer_booking_notifications')
ORDER BY routine_name, specific_name;



-- SECTION 6A: Customer booking creation with DB-generated reference
-- Kaam Saathi: create customer bookings and return the database-generated reference.
-- Run in Supabase SQL Editor before the final website deployment.

CREATE OR REPLACE FUNCTION public.create_customer_booking(
  p_customer_name text,
  p_phone text,
  p_service text,
  p_area text,
  p_preferred_time text DEFAULT NULL,
  p_details text DEFAULT NULL
)
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $function$
DECLARE
  v_booking_code text;
BEGIN
  IF nullif(btrim(p_customer_name), '') IS NULL
     OR length(btrim(p_customer_name)) > 100 THEN
    RAISE EXCEPTION 'Please enter a valid customer name';
  END IF;
  IF nullif(btrim(p_phone), '') IS NULL
     OR length(btrim(p_phone)) > 15
     OR btrim(p_phone) !~ '^[0-9+ -]{10,15}
-- Completing an assigned booking updates its assignment row too, which invokes
-- the existing worker availability synchronization trigger.
CREATE OR REPLACE FUNCTION public.admin_update_booking_status(
  p_booking_id uuid,
  p_new_status text
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $function$
DECLARE
  v_worker_id uuid;
  v_current_status text;
  v_updated integer;
  v_assignment_updated integer;
BEGIN
  IF auth.uid() IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.admin_users a WHERE a.user_id = auth.uid()
  ) THEN
    RAISE EXCEPTION 'Admin access required';
  END IF;

  IF p_new_status IS NULL OR p_new_status NOT IN ('Accepted', 'Rejected', 'Completed') THEN
    RAISE EXCEPTION 'Invalid Admin booking status';
  END IF;

  -- Lock order: booking first, then worker.
  SELECT b.assigned_worker_id, b.status
  INTO v_worker_id, v_current_status
  FROM public.bookings b
  WHERE b.id = p_booking_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Booking not found';
  END IF;

  -- Repeating the current status is a harmless no-op.
  IF v_current_status = p_new_status THEN
    RETURN true;
  END IF;

  -- Rejected and Completed are terminal states.
  IF v_current_status IN ('Rejected', 'Completed') THEN
    RAISE EXCEPTION 'Rejected or Completed booking cannot be reopened or changed';
  END IF;

  IF v_worker_id IS NOT NULL THEN
    PERFORM 1 FROM public.workers w WHERE w.id = v_worker_id FOR UPDATE;
  END IF;

  -- Rejecting an assigned booking cancels its active assignment and
  -- clears assigned_worker_id so worker availability can be refreshed.
  IF p_new_status = 'Rejected' AND v_worker_id IS NOT NULL THEN
    UPDATE public.booking_assignments
    SET assignment_status = 'Cancelled'
    WHERE booking_id = p_booking_id
      AND worker_id = v_worker_id
      AND assignment_status = 'Assigned';

    GET DIAGNOSTICS v_assignment_updated = ROW_COUNT;

    IF v_assignment_updated = 0 THEN
      PERFORM public.refresh_worker_availability(v_worker_id);
    END IF;

    UPDATE public.bookings
    SET status = 'Rejected',
        assigned_worker_id = NULL
    WHERE id = p_booking_id;
  ELSE
    UPDATE public.bookings
    SET status = p_new_status
    WHERE id = p_booking_id;
  END IF;

  GET DIAGNOSTICS v_updated = ROW_COUNT;
  IF v_updated <> 1 THEN
    RETURN false;
  END IF;

  IF p_new_status = 'Completed' AND v_worker_id IS NOT NULL THEN
    UPDATE public.booking_assignments
    SET assignment_status = 'Completed'
    WHERE booking_id = p_booking_id
      AND worker_id = v_worker_id
      AND assignment_status = 'Assigned';

    GET DIAGNOSTICS v_assignment_updated = ROW_COUNT;
    IF v_assignment_updated <> 1 THEN
      RAISE EXCEPTION 'Active assignment record not found; verify the booking assignment';
    END IF;
  END IF;

  RETURN true;
END;
$function$;

REVOKE ALL ON FUNCTION public.admin_update_booking_status(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_update_booking_status(uuid, text) TO authenticated;


-- SECTION 7: Secure Worker assigned bookings with booking-specific rate
-- KAAM SAATHI: secure Worker assigned-bookings RPC with booking-specific rate
-- Returns only bookings assigned to the authenticated, approved worker.
-- The assigned rate comes from booking_assignments, with workers.rate as fallback.

CREATE OR REPLACE FUNCTION public.get_worker_assigned_bookings()
RETURNS TABLE (
  id uuid,
  created_at timestamptz,
  customer_name text,
  phone text,
  service text,
  area text,
  preferred_time text,
  details text,
  status text,
  assigned_rate text
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $function$
  SELECT
    b.id,
    b.created_at,
    b.customer_name,
    b.phone,
    b.service,
    b.area,
    b.preferred_time,
    b.details,
    b.status::text,
    COALESCE(a.assigned_rate, w.rate)::text AS assigned_rate
  FROM public.bookings b
  JOIN public.workers w
    ON w.id = b.assigned_worker_id
  LEFT JOIN LATERAL (
    SELECT ba.assigned_rate
    FROM public.booking_assignments ba
    WHERE ba.booking_id = b.id
      AND ba.worker_id = w.id
      AND ba.assignment_status IN ('Assigned', 'Completed')
    ORDER BY ba.assigned_at DESC
    LIMIT 1
  ) a ON true
  WHERE auth.uid() IS NOT NULL
    AND w.auth_user_id = auth.uid()
    AND w.status = 'Approved'
  ORDER BY b.created_at DESC
  LIMIT 100;
$function$;

REVOKE ALL ON FUNCTION public.get_worker_assigned_bookings()
FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_worker_assigned_bookings()
TO authenticated;

SELECT
  p.oid::regprocedure AS function_signature,
  p.prosecdef AS security_definer,
  p.proacl AS permissions
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'public'
  AND p.proname = 'get_worker_assigned_bookings';

-- FINAL COMBINED VERIFICATION
SELECT routine_name, specific_name
FROM information_schema.routines
WHERE routine_schema = 'public'
  AND routine_name IN (
    'admin_assign_worker_to_booking',
    'worker_update_booking_status',
    'get_booking_tracking',
    'get_customer_booking_notifications',
    'get_worker_booking_notifications',
    'get_admin_booking_notifications'
  )
ORDER BY routine_name, specific_name;
 THEN
    RAISE EXCEPTION 'Please enter a valid mobile number';
  END IF;
  IF nullif(btrim(p_service), '') IS NULL
     OR nullif(btrim(p_area), '') IS NULL THEN
    RAISE EXCEPTION 'Service and area are required';
  END IF;

  INSERT INTO public.bookings (
    customer_name, phone, service, area, preferred_time, details
  )
  VALUES (
    btrim(p_customer_name), btrim(p_phone), btrim(p_service), btrim(p_area),
    nullif(btrim(p_preferred_time), ''), nullif(btrim(p_details), '')
  )
  RETURNING booking_code INTO v_booking_code;

  RETURN v_booking_code;
END;
$function$;

REVOKE ALL ON FUNCTION public.create_customer_booking(text, text, text, text, text, text)
FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.create_customer_booking(text, text, text, text, text, text)
TO anon, authenticated;

SELECT p.proname AS function_name, p.prosecdef AS security_definer, p.proacl AS permissions
FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'public' AND p.proname = 'create_customer_booking';


-- SECTION 6: Secure Admin booking status updates
-- Completing an assigned booking updates its assignment row too, which invokes
-- the existing worker availability synchronization trigger.
CREATE OR REPLACE FUNCTION public.admin_update_booking_status(
  p_booking_id uuid,
  p_new_status text
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $function$
DECLARE
  v_worker_id uuid;
  v_current_status text;
  v_updated integer;
  v_assignment_updated integer;
BEGIN
  IF auth.uid() IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.admin_users a WHERE a.user_id = auth.uid()
  ) THEN
    RAISE EXCEPTION 'Admin access required';
  END IF;

  IF p_new_status IS NULL OR p_new_status NOT IN ('Accepted', 'Rejected', 'Completed') THEN
    RAISE EXCEPTION 'Invalid Admin booking status';
  END IF;

  -- Lock order: booking first, then worker (same order as other booking RPCs).
  SELECT b.assigned_worker_id, b.status
  INTO v_worker_id, v_current_status
  FROM public.bookings b
  WHERE b.id = p_booking_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Booking not found';
  END IF;

  IF v_current_status = 'Completed' AND p_new_status <> 'Completed' THEN
    RAISE EXCEPTION 'Completed booking cannot be reopened by this action';
  END IF;

  IF v_worker_id IS NOT NULL THEN
    PERFORM 1 FROM public.workers w WHERE w.id = v_worker_id FOR UPDATE;
  END IF;

  -- Rejecting an assigned booking must cancel its active assignment and
  -- clear assigned_worker_id so the worker can become Available again.
  IF p_new_status = 'Rejected' AND v_worker_id IS NOT NULL THEN
    UPDATE public.booking_assignments
    SET assignment_status = 'Cancelled'
    WHERE booking_id = p_booking_id
      AND worker_id = v_worker_id
      AND assignment_status = 'Assigned';

    GET DIAGNOSTICS v_assignment_updated = ROW_COUNT;

    -- Normally the assignment trigger refreshes availability. If an older
    -- booking has no matching active assignment row, refresh explicitly.
    IF v_assignment_updated = 0 THEN
      PERFORM public.refresh_worker_availability(v_worker_id);
    END IF;

    UPDATE public.bookings
    SET status = 'Rejected',
        assigned_worker_id = NULL
    WHERE id = p_booking_id;
  ELSE
    UPDATE public.bookings
    SET status = p_new_status
    WHERE id = p_booking_id;
  END IF;

  GET DIAGNOSTICS v_updated = ROW_COUNT;
  IF v_updated <> 1 THEN
    RETURN false;
  END IF;

  IF p_new_status = 'Completed' AND v_worker_id IS NOT NULL THEN
    UPDATE public.booking_assignments
    SET assignment_status = 'Completed'
    WHERE booking_id = p_booking_id
      AND worker_id = v_worker_id
      AND assignment_status = 'Assigned';

    GET DIAGNOSTICS v_assignment_updated = ROW_COUNT;
    IF v_assignment_updated <> 1 THEN
      RAISE EXCEPTION 'Active assignment record not found; verify the booking assignment';
    END IF;
  END IF;

  RETURN true;
END;
$function$;

REVOKE ALL ON FUNCTION public.admin_update_booking_status(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_update_booking_status(uuid, text) TO authenticated;




-- SECTION 7: Secure Worker assigned bookings with booking-specific rate
-- KAAM SAATHI: secure Worker assigned-bookings RPC with booking-specific rate
-- Returns only bookings assigned to the authenticated, approved worker.
-- The assigned rate comes from booking_assignments, with workers.rate as fallback.

CREATE OR REPLACE FUNCTION public.get_worker_assigned_bookings()
RETURNS TABLE (
  id uuid,
  created_at timestamptz,
  customer_name text,
  phone text,
  service text,
  area text,
  preferred_time text,
  details text,
  status text,
  assigned_rate text
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $function$
  SELECT
    b.id,
    b.created_at,
    b.customer_name,
    b.phone,
    b.service,
    b.area,
    b.preferred_time,
    b.details,
    b.status::text,
    COALESCE(a.assigned_rate, w.rate)::text AS assigned_rate
  FROM public.bookings b
  JOIN public.workers w
    ON w.id = b.assigned_worker_id
  LEFT JOIN LATERAL (
    SELECT ba.assigned_rate
    FROM public.booking_assignments ba
    WHERE ba.booking_id = b.id
      AND ba.worker_id = w.id
      AND ba.assignment_status IN ('Assigned', 'Completed')
    ORDER BY ba.assigned_at DESC
    LIMIT 1
  ) a ON true
  WHERE auth.uid() IS NOT NULL
    AND w.auth_user_id = auth.uid()
    AND w.status = 'Approved'
  ORDER BY b.created_at DESC
  LIMIT 100;
$function$;

REVOKE ALL ON FUNCTION public.get_worker_assigned_bookings()
FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_worker_assigned_bookings()
TO authenticated;

SELECT
  p.oid::regprocedure AS function_signature,
  p.prosecdef AS security_definer,
  p.proacl AS permissions
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'public'
  AND p.proname = 'get_worker_assigned_bookings';

-- FINAL COMBINED VERIFICATION
SELECT routine_name, specific_name
FROM information_schema.routines
WHERE routine_schema = 'public'
  AND routine_name IN (
    'admin_assign_worker_to_booking',
    'worker_update_booking_status',
    'get_booking_tracking',
    'get_customer_booking_notifications',
    'get_worker_booking_notifications',
    'get_admin_booking_notifications'
  )
ORDER BY routine_name, specific_name;
