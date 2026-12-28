-- LEGACY / DO NOT RUN on the current Kaam Saathi database.
-- This older migration is superseded by the verified current RPC migrations.
-- Re-running it can restore outdated function signatures, permissions, or logic.
-- Retained for historical reference only.

-- Kaam Saathi: password-based worker login without SMS OTP.
-- Run after enabling Supabase Email provider. Do NOT enable Phone provider.
-- Admin creates each worker Auth user manually, then links auth_user_id to workers.id.

ALTER TABLE public.workers
ADD COLUMN IF NOT EXISTS auth_user_id uuid UNIQUE REFERENCES auth.users(id) ON DELETE SET NULL;

-- Replace phone-JWT based worker row policies with Auth user mapping.
DROP POLICY IF EXISTS "Workers can view own profile" ON public.workers;
CREATE POLICY "Workers can view own profile"
ON public.workers FOR SELECT TO authenticated
USING (auth_user_id = auth.uid());

DROP POLICY IF EXISTS "Workers can view assigned bookings" ON public.bookings;
CREATE POLICY "Workers can view assigned bookings"
ON public.bookings FOR SELECT TO authenticated
USING (
  EXISTS (
    SELECT 1 FROM public.workers w
    WHERE w.id = bookings.assigned_worker_id
      AND w.auth_user_id = auth.uid()
      AND w.status = 'Approved'
  )
);

-- Worker may update only the status of a booking assigned to their linked profile.
CREATE OR REPLACE FUNCTION public.worker_update_booking_status(p_booking_id uuid, p_new_status text)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE v_updated integer;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Login required'; END IF;
  IF p_new_status NOT IN ('In Progress', 'Completed') THEN RAISE EXCEPTION 'Invalid booking status'; END IF;

  UPDATE public.bookings b
  SET status = p_new_status
  WHERE b.id = p_booking_id
    AND EXISTS (
      SELECT 1 FROM public.workers w
      WHERE w.id = b.assigned_worker_id
        AND w.auth_user_id = auth.uid()
        AND w.status = 'Approved'
    )
    AND COALESCE(b.status, '') IN ('Assigned', 'Accepted', 'In Progress');

  GET DIAGNOSTICS v_updated = ROW_COUNT;
  RETURN v_updated = 1;
END;
$$;

REVOKE ALL ON FUNCTION public.worker_update_booking_status(uuid, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.worker_update_booking_status(uuid, text) TO authenticated;

-- Worker notifications use the linked Auth user, not an SMS phone claim.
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

REVOKE ALL ON FUNCTION public.get_worker_booking_notifications() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_worker_booking_notifications() TO authenticated;

SELECT column_name, data_type
FROM information_schema.columns
WHERE table_schema = 'public' AND table_name = 'workers' AND column_name = 'auth_user_id';
