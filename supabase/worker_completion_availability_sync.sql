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
