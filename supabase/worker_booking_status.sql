-- Kaam Saathi: worker may update only status of their own assigned bookings.
-- Run once in Supabase SQL Editor after Phone Auth is configured.

CREATE OR REPLACE FUNCTION public.worker_update_booking_status(p_booking_id uuid, p_new_status text)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_phone text;
  v_updated integer;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Login required'; END IF;
  IF p_new_status NOT IN ('In Progress', 'Completed') THEN RAISE EXCEPTION 'Invalid booking status'; END IF;
  v_phone := right(regexp_replace(COALESCE(auth.jwt() ->> 'phone', ''), '[^0-9]', '', 'g'), 10);
  IF length(v_phone) <> 10 THEN RAISE EXCEPTION 'Authenticated phone number is missing or invalid'; END IF;

  UPDATE public.bookings AS b
  SET status = p_new_status
  WHERE b.id = p_booking_id
    AND b.assigned_worker_id IN (
      SELECT w.id FROM public.workers AS w
      WHERE right(regexp_replace(COALESCE(w.phone, ''), '[^0-9]', '', 'g'), 10) = v_phone
        AND w.status = 'Approved'
    )
    AND COALESCE(b.status, '') IN ('Assigned', 'Accepted', 'In Progress');

  GET DIAGNOSTICS v_updated = ROW_COUNT;
  RETURN v_updated = 1;
END;
$$;

REVOKE ALL ON FUNCTION public.worker_update_booking_status(uuid, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.worker_update_booking_status(uuid, text) TO authenticated;

SELECT routine_name FROM information_schema.routines
WHERE routine_schema = 'public' AND routine_name = 'worker_update_booking_status';
