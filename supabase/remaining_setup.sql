-- LEGACY / DO NOT RUN on the current Kaam Saathi database.
-- This older migration is superseded by the verified current RPC migrations.
-- Re-running it can restore outdated function signatures, permissions, or logic.
-- Retained for historical reference only.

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
    'get_admin_booking_notifications'
  )
ORDER BY routine_name;
