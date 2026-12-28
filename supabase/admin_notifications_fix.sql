-- LEGACY / DO NOT RUN on the current Kaam Saathi database.
-- This older migration is superseded by the verified current RPC migrations.
-- Re-running it can restore outdated function signatures, permissions, or logic.
-- Retained for historical reference only.

-- Kaam Saathi: Admin notifications RPC fix
-- Apply this SQL in the Supabase SQL Editor while logged in as project owner.
-- The RPC itself still requires an authenticated Admin session when called by the website.

DROP FUNCTION IF EXISTS public.get_admin_booking_notifications();

CREATE OR REPLACE FUNCTION public.get_admin_booking_notifications()
RETURNS TABLE (
  notification_id uuid,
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
    SELECT 1
    FROM public.admin_users a
    WHERE a.user_id = auth.uid()
  ) THEN
    RAISE EXCEPTION 'Admin access required';
  END IF;

  RETURN QUERY
  SELECT
    n.id,
    n.reference_id,
    COALESCE(b.customer_name, w.name)::text,
    COALESCE(b.phone, w.phone)::text,
    COALESCE(b.service, w.skill)::text,
    COALESCE(b.area, w.service_area)::text,
    n.notification_type::text,
    n.message::text,
    n.created_at
  FROM public.admin_notifications n
  LEFT JOIN public.bookings b
    ON n.notification_type = 'booking'
   AND n.reference_id = b.id
  LEFT JOIN public.workers w
    ON n.notification_type = 'worker'
   AND n.reference_id = w.id
  ORDER BY n.created_at DESC
  LIMIT 100;
END;
$$;

REVOKE ALL ON FUNCTION public.get_admin_booking_notifications()
FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.get_admin_booking_notifications()
TO authenticated;
