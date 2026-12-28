-- Kaam Saathi: make Rejected and Completed booking statuses terminal.
-- Run once in Supabase SQL Editor. Same-status retries are harmless.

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

SELECT
  p.oid::regprocedure AS function_signature,
  p.prosecdef AS security_definer,
  p.proacl AS permissions
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'public'
  AND p.proname = 'admin_update_booking_status';