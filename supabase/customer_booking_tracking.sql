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
