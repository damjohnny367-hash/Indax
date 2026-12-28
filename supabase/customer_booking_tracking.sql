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
    COALESCE(a.assigned_rate, w.rate)::text
  FROM public.bookings AS b
  LEFT JOIN public.workers AS w ON w.id = b.assigned_worker_id
  LEFT JOIN LATERAL (
    SELECT ba.assigned_rate
    FROM public.booking_assignments AS ba
    WHERE ba.booking_id = b.id
      AND ba.worker_id = w.id
      AND ba.assignment_status IN ('Assigned', 'Completed')
    ORDER BY ba.assigned_at DESC
    LIMIT 1
  ) AS a ON true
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
