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
