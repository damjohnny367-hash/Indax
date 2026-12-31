-- Kaam Saathi: require complete customer address and scheduled booking date/time.
-- Apply once in Supabase SQL Editor before deploying the matching website files.

ALTER TABLE public.bookings
  ADD COLUMN IF NOT EXISTS full_address text,
  ADD COLUMN IF NOT EXISTS landmark text,
  ADD COLUMN IF NOT EXISTS pincode text,
  ADD COLUMN IF NOT EXISTS booking_date date,
  ADD COLUMN IF NOT EXISTS booking_time time;

CREATE OR REPLACE FUNCTION public.create_customer_booking(
  p_customer_name text,
  p_phone text,
  p_service text,
  p_area text,
  p_preferred_time text,
  p_details text,
  p_full_address text,
  p_landmark text,
  p_pincode text,
  p_booking_date date,
  p_booking_time time
)
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $function$
DECLARE
  v_booking_code text;
  v_phone_digits text;
BEGIN
  IF nullif(btrim(p_customer_name), '') IS NULL OR length(btrim(p_customer_name)) > 100 THEN
    RAISE EXCEPTION 'कृपया सही पूरा नाम भरें';
  END IF;
  v_phone_digits := regexp_replace(coalesce(p_phone, ''), '[^0-9]', '', 'g');
  IF v_phone_digits !~ '^[0-9]{10}$' THEN
    RAISE EXCEPTION 'कृपया 10 अंकों का मोबाइल नंबर भरें';
  END IF;
  IF nullif(btrim(p_service), '') IS NULL OR length(btrim(p_service)) > 100 THEN
    RAISE EXCEPTION 'कृपया सेवा चुनें';
  END IF;
  IF nullif(btrim(p_area), '') IS NULL OR length(btrim(p_area)) > 200 THEN
    RAISE EXCEPTION 'कृपया शहर / इलाका भरें';
  END IF;
  IF nullif(btrim(p_full_address), '') IS NULL OR length(btrim(p_full_address)) > 500 THEN
    RAISE EXCEPTION 'पूरा पता जरूरी है';
  END IF;
  IF nullif(btrim(p_landmark), '') IS NULL OR length(btrim(p_landmark)) > 150 THEN
    RAISE EXCEPTION 'Landmark जरूरी है';
  END IF;
  IF coalesce(p_pincode, '') !~ '^[0-9]{6}$' THEN
    RAISE EXCEPTION 'PIN Code 6 अंकों का होना चाहिए';
  END IF;
  IF p_booking_date IS NULL OR p_booking_date < current_date THEN
    RAISE EXCEPTION 'बुकिंग की तारीख आज या भविष्य की होनी चाहिए';
  END IF;
  IF p_booking_time IS NULL THEN
    RAISE EXCEPTION 'बुकिंग का समय चुनें';
  END IF;
  IF nullif(btrim(p_details), '') IS NULL OR length(btrim(p_details)) > 1000 THEN
    RAISE EXCEPTION 'काम का विवरण जरूरी है';
  END IF;

  INSERT INTO public.bookings (
    customer_name, phone, service, area, preferred_time, details,
    full_address, landmark, pincode, booking_date, booking_time
  )
  VALUES (
    btrim(p_customer_name), btrim(p_phone), btrim(p_service), btrim(p_area),
    p_booking_date::text || ' ' || to_char(p_booking_time, 'HH24:MI'),
    btrim(p_details), btrim(p_full_address), btrim(p_landmark),
    p_pincode, p_booking_date, p_booking_time
  )
  RETURNING booking_code INTO v_booking_code;
  RETURN v_booking_code;
END;
$function$;

-- Disable the old public 6-argument entry point so required address/date fields cannot be bypassed.
REVOKE ALL ON FUNCTION public.create_customer_booking(text,text,text,text,text,text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.create_customer_booking(text,text,text,text,text,text,text,text,text,date,time) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.create_customer_booking(text,text,text,text,text,text,text,text,text,date,time) TO anon, authenticated;

DROP FUNCTION IF EXISTS public.get_worker_assigned_bookings();

CREATE FUNCTION public.get_worker_assigned_bookings()
RETURNS TABLE (
  id uuid,
  created_at timestamptz,
  customer_name text,
  phone text,
  service text,
  area text,
  full_address text,
  landmark text,
  pincode text,
  booking_date date,
  booking_time time,
  preferred_time text,
  details text,
  status text,
  assigned_rate text
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $function$
  SELECT b.id, b.created_at, b.customer_name, b.phone, b.service, b.area,
         b.full_address, b.landmark, b.pincode, b.booking_date, b.booking_time,
         b.preferred_time, b.details, b.status::text,
         COALESCE(a.assigned_rate, w.rate)::text
  FROM public.bookings b
  JOIN public.workers w ON w.id = b.assigned_worker_id
  LEFT JOIN LATERAL (
    SELECT ba.assigned_rate FROM public.booking_assignments ba
    WHERE ba.booking_id = b.id AND ba.worker_id = w.id
      AND ba.assignment_status IN ('Assigned', 'Completed')
    ORDER BY ba.assigned_at DESC LIMIT 1
  ) a ON true
  WHERE auth.uid() IS NOT NULL AND w.auth_user_id = auth.uid() AND w.status = 'Approved'
  ORDER BY b.created_at DESC LIMIT 100;
$function$;

REVOKE ALL ON FUNCTION public.get_worker_assigned_bookings() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_worker_assigned_bookings() TO authenticated;

-- Verify the required booking columns and public RPC grants.
SELECT column_name, data_type
FROM information_schema.columns
WHERE table_schema='public' AND table_name='bookings'
  AND column_name IN ('full_address','landmark','pincode','booking_date','booking_time')
ORDER BY column_name;

SELECT p.oid::regprocedure AS function_signature,
       has_function_privilege('anon',p.oid,'EXECUTE') AS anon_can_execute,
       has_function_privilege('authenticated',p.oid,'EXECUTE') AS authenticated_can_execute
FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
WHERE n.nspname='public' AND p.proname IN ('create_customer_booking','get_worker_assigned_bookings')
ORDER BY p.proname;
