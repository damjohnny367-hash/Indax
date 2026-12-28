-- Kaam Saathi: create customer bookings and return the database-generated reference.
-- Run in Supabase SQL Editor before the final website deployment.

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
BEGIN
  IF nullif(btrim(p_customer_name), '') IS NULL
     OR length(btrim(p_customer_name)) > 100 THEN
    RAISE EXCEPTION 'Please enter a valid customer name';
  END IF;
  IF nullif(btrim(p_phone), '') IS NULL
     OR length(btrim(p_phone)) > 15
     OR btrim(p_phone) !~ '^[0-9+ -]{10,15}$' THEN
    RAISE EXCEPTION 'Please enter a valid mobile number';
  END IF;
  IF nullif(btrim(p_service), '') IS NULL
     OR nullif(btrim(p_area), '') IS NULL THEN
    RAISE EXCEPTION 'Service and area are required';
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

REVOKE ALL ON FUNCTION public.create_customer_booking(text, text, text, text, text, text)
FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.create_customer_booking(text, text, text, text, text, text)
TO anon, authenticated;

SELECT p.proname AS function_name, p.prosecdef AS security_definer, p.proacl AS permissions
FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'public' AND p.proname = 'create_customer_booking';
