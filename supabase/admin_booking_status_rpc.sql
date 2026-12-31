-- KAAM SAATHI: secure Admin booking status RPC
-- Admin-only status updates. Completing an assigned booking also completes
-- its assignment row, allowing the existing availability-sync trigger to run.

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

  UPDATE public.bookings
  SET status = p_new_status
  WHERE id = p_booking_id;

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

REVOKE ALL ON FUNCTION public.admin_update_booking_status(uuid, text)
FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_update_booking_status(uuid, text)
TO authenticated;

SELECT p.proname AS function_name,
       p.prosecdef AS security_definer,
       has_function_privilege('authenticated', p.oid, 'EXECUTE') AS authenticated_can_execute
FROM pg_proc p
WHERE p.proname = 'admin_update_booking_status'
  AND p.pronamespace = 'public'::regnamespace;
