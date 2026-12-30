-- Kaam Saathi: harden customer booking input and tracking lookup validation.
-- Run once in Supabase SQL Editor. Safe to re-run; function signatures/return types unchanged.

CREATE OR REPLACE FUNCTION public.create_customer_booking(
  p_customer_name text,
  p_phone text,
  p_service text,
  p_area text,
  p_preferred_time text DEFAULT NULL,
  p_details text DEFAULT NULL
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
  IF nullif(btrim(p_customer_name), '') IS NULL
     OR length(btrim(p_customer_name)) > 100 THEN
    RAISE EXCEPTION 'Please enter a valid customer name';
  END IF;

  v_phone_digits := regexp_replace(coalesce(p_phone, ''), '[^0-9]', '', 'g');
  IF length(btrim(coalesce(p_phone, ''))) > 15
     OR v_phone_digits !~ '^[0-9]{10,15}$'
     OR btrim(p_phone) !~ '^[0-9+ -]{10,15}$' THEN
    RAISE EXCEPTION 'Please enter a valid 10-digit mobile number';
  END IF;

  IF nullif(btrim(p_service), '') IS NULL OR length(btrim(p_service)) > 100 THEN
    RAISE EXCEPTION 'Please enter a valid service';
  END IF;
  IF nullif(btrim(p_area), '') IS NULL OR length(btrim(p_area)) > 200 THEN
    RAISE EXCEPTION 'Please enter a valid area';
  END IF;
  IF length(coalesce(p_preferred_time, '')) > 100 THEN
    RAISE EXCEPTION 'Preferred time is too long';
  END IF;
  IF length(coalesce(p_details, '')) > 1000 THEN
    RAISE EXCEPTION 'Booking details are too long';
  END IF;

  INSERT INTO public.bookings (
    customer_name, phone, service, area, preferred_time, details
  )
  VALUES (
    btrim(p_customer_name), btrim(p_phone), btrim(p_service), btrim(p_area),
    nullif(btrim(p_preferred_time), ''), nullif(btrim(p_details), '')
  )
  RETURNING booking_code INTO v_booking_code;

  RETURN v_booking_code;
END;
$function$;

REVOKE ALL ON FUNCTION public.create_customer_booking(text, text, text, text, text, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.create_customer_booking(text, text, text, text, text, text) TO anon, authenticated;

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
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $function$
DECLARE
  v_phone_digits text;
BEGIN
  v_phone_digits := regexp_replace(coalesce(p_phone, ''), '[^0-9]', '', 'g');
  IF nullif(btrim(p_booking_code), '') IS NULL OR length(btrim(p_booking_code)) > 30 THEN
    RAISE EXCEPTION 'Please enter a valid booking reference number';
  END IF;
  IF v_phone_digits !~ '^[0-9]{10,15}$' THEN
    RAISE EXCEPTION 'Please enter a valid 10-digit mobile number';
  END IF;

  RETURN QUERY
  SELECT
    b.status::text,
    b.service::text,
    b.area::text,
    b.preferred_time::text,
    b.created_at,
    w.name::text,
    w.skill::text,
    COALESCE(active_assignment.assigned_rate, w.rate)::text
  FROM public.bookings AS b
  LEFT JOIN LATERAL (
    SELECT a.worker_id, a.assigned_rate
    FROM public.booking_assignments AS a
    WHERE a.booking_id = b.id
      AND a.assignment_status IN ('Assigned', 'Completed')
    ORDER BY a.assigned_at DESC
    LIMIT 1
  ) AS active_assignment ON true
  LEFT JOIN public.workers AS w ON w.id = active_assignment.worker_id
  WHERE upper(b.booking_code) = upper(btrim(p_booking_code))
    AND right(regexp_replace(coalesce(b.phone, ''), '[^0-9]', '', 'g'), 10)
        = right(v_phone_digits, 10)
  LIMIT 1;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_customer_booking_notifications(
  p_booking_code text,
  p_phone text
)
RETURNS TABLE (
  notification_message text,
  notification_created_at timestamptz
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $function$
DECLARE
  v_phone_digits text;
BEGIN
  v_phone_digits := regexp_replace(coalesce(p_phone, ''), '[^0-9]', '', 'g');
  IF nullif(btrim(p_booking_code), '') IS NULL OR length(btrim(p_booking_code)) > 30 THEN
    RAISE EXCEPTION 'Please enter a valid booking reference number';
  END IF;
  IF v_phone_digits !~ '^[0-9]{10,15}$' THEN
    RAISE EXCEPTION 'Please enter a valid 10-digit mobile number';
  END IF;

  RETURN QUERY
  SELECT n.message::text, n.created_at
  FROM public.booking_notifications n
  JOIN public.bookings b ON b.id = n.booking_id
  WHERE upper(b.booking_code) = upper(btrim(p_booking_code))
    AND right(regexp_replace(coalesce(b.phone, ''), '[^0-9]', '', 'g'), 10)
        = right(v_phone_digits, 10)
  ORDER BY n.created_at DESC
  LIMIT 30;
END;
$function$;

REVOKE ALL ON FUNCTION public.get_booking_tracking(text, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.get_customer_booking_notifications(text, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_booking_tracking(text, text) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.get_customer_booking_notifications(text, text) TO anon, authenticated;

-- Verify function definitions and permissions after applying this migration.
SELECT p.oid::regprocedure AS function_name,
       p.prosecdef AS security_definer,
       has_function_privilege('anon', p.oid, 'EXECUTE') AS anon_can_execute,
       has_function_privilege('authenticated', p.oid, 'EXECUTE') AS authenticated_can_execute
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'public'
  AND p.proname IN ('create_customer_booking', 'get_booking_tracking', 'get_customer_booking_notifications')
ORDER BY p.proname, p.oid::regprocedure::text;
