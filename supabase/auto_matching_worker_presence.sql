-- Kaam Saathi: online preference, safe public worker cards, automatic matching and booking-specific worker reveal.
-- Apply after customer_booking_required_details.sql and existing assignment/availability migrations.

ALTER TABLE public.workers
  ADD COLUMN IF NOT EXISTS online_preference boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS photo_url text;

UPDATE public.workers
SET online_preference = (availability = 'Available')
WHERE online_preference = false AND availability = 'Available';

-- Worker can change their own online preference only after approval.
CREATE OR REPLACE FUNCTION public.worker_set_online(p_online boolean)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE v_worker_id uuid;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Login required'; END IF;
  SELECT id INTO v_worker_id
  FROM public.workers
  WHERE auth_user_id = auth.uid() AND status = 'Approved'
  FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Approved worker profile not found'; END IF;

  IF p_online AND EXISTS (
    SELECT 1 FROM public.booking_assignments
    WHERE worker_id = v_worker_id AND assignment_status = 'Assigned'
  ) THEN
    RAISE EXCEPTION 'आपका एक काम चल रहा है। पूरा होने के बाद Online हो सकेंगे।';
  END IF;

  UPDATE public.workers
  SET online_preference = p_online,
      availability = CASE WHEN p_online THEN 'Available' ELSE 'Unavailable' END
  WHERE id = v_worker_id;
  RETURN true;
END;
$$;
REVOKE ALL ON FUNCTION public.worker_set_online(boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.worker_set_online(boolean) TO authenticated;

-- Assignment makes a worker Busy; completion/cancellation restores their saved online preference.
CREATE OR REPLACE FUNCTION public.sync_worker_availability_from_assignment()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE v_worker_id uuid;
BEGIN
  v_worker_id := COALESCE(NEW.worker_id, OLD.worker_id);
  IF TG_OP = 'INSERT' AND NEW.assignment_status = 'Assigned' THEN
    UPDATE public.workers SET availability = 'Unavailable' WHERE id = v_worker_id;
  ELSIF TG_OP = 'UPDATE' THEN
    IF NEW.assignment_status = 'Assigned' THEN
      UPDATE public.workers SET availability = 'Unavailable' WHERE id = v_worker_id;
    ELSIF OLD.assignment_status = 'Assigned'
      AND NEW.assignment_status IN ('Completed','Cancelled') THEN
      UPDATE public.workers
      SET availability = CASE WHEN online_preference THEN 'Available' ELSE 'Unavailable' END
      WHERE id = v_worker_id;
    END IF;
  END IF;
  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS booking_assignment_worker_availability_sync ON public.booking_assignments;
CREATE TRIGGER booking_assignment_worker_availability_sync
AFTER INSERT OR UPDATE ON public.booking_assignments
FOR EACH ROW EXECUTE FUNCTION public.sync_worker_availability_from_assignment();

-- NULL assigned_by identifies a system-generated assignment (customer booking).
ALTER TABLE public.booking_assignments ALTER COLUMN assigned_by DROP NOT NULL;

-- Automatic assignment: same area first; if none, use another area.
CREATE OR REPLACE FUNCTION public.auto_assign_customer_booking(p_booking_id uuid)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_booking public.bookings%ROWTYPE;
  v_worker public.workers%ROWTYPE;
BEGIN
  SELECT * INTO v_booking FROM public.bookings WHERE id = p_booking_id FOR UPDATE;
  IF NOT FOUND OR v_booking.assigned_worker_id IS NOT NULL
     OR COALESCE(v_booking.status,'Pending') IN ('Completed','Rejected') THEN
    RETURN false;
  END IF;

  SELECT w.* INTO v_worker
  FROM public.workers w
  WHERE w.status = 'Approved'
    AND w.availability = 'Available'
    AND w.online_preference = true
    AND (
      lower(COALESCE(w.skill,'')) LIKE '%' || lower(COALESCE(v_booking.service,'')) || '%'
      OR lower(COALESCE(v_booking.service,'')) LIKE '%' || lower(COALESCE(w.skill,'')) || '%'
      OR EXISTS (SELECT 1 FROM unnest(COALESCE(w.skills, ARRAY[]::text[])) s
                 WHERE lower(s) LIKE '%' || lower(COALESCE(v_booking.service,'')) || '%'
                    OR lower(COALESCE(v_booking.service,'')) LIKE '%' || lower(s) || '%')
      OR (
        CASE
          WHEN lower(v_booking.service) LIKE '%electric%' OR v_booking.service LIKE '%इलेक्ट्र%' THEN
            lower(w.skill) LIKE '%electric%' OR lower(w.skill) LIKE '%wire%'
          WHEN lower(v_booking.service) LIKE '%plumb%' OR v_booking.service LIKE '%प्लंबर%' THEN
            lower(w.skill) LIKE '%plumb%'
          WHEN lower(v_booking.service) LIKE '%carpent%' OR v_booking.service LIKE '%बढ़ई%' THEN
            lower(w.skill) LIKE '%carpent%' OR w.skill LIKE '%बढ़ई%'
          WHEN lower(v_booking.service) LIKE '%paint%' OR v_booking.service LIKE '%पेंटर%' THEN
            lower(w.skill) LIKE '%paint%'
          WHEN lower(v_booking.service) LIKE '%ac%' OR lower(v_booking.service) LIKE '%cooler%' OR v_booking.service LIKE '%AC%' THEN
            lower(w.skill) LIKE '%ac%' OR lower(w.skill) LIKE '%cooler%'
          WHEN lower(v_booking.service) LIKE '%mobile%' OR v_booking.service LIKE '%मोबाइल%' THEN
            lower(w.skill) LIKE '%mobile%' OR lower(w.skill) LIKE '%मोबाइल%'
          WHEN lower(v_booking.service) LIKE '%clean%' OR v_booking.service LIKE '%सफाई%' THEN
            lower(w.skill) LIKE '%clean%' OR w.skill LIKE '%सफाई%'
          WHEN lower(v_booking.service) LIKE '%mason%' OR lower(v_booking.service) LIKE '%construction%' OR v_booking.service LIKE '%मिस्त्री%' THEN
            lower(w.skill) LIKE '%mason%' OR lower(w.skill) LIKE '%construct%' OR w.skill LIKE '%मिस्त्री%'
          ELSE false
        END
      )
    )
  ORDER BY
    CASE WHEN lower(trim(COALESCE(w.service_area,''))) = lower(trim(COALESCE(v_booking.area,''))) THEN 0 ELSE 1 END,
    w.created_at
  LIMIT 1
  FOR UPDATE SKIP LOCKED;

  IF NOT FOUND THEN RETURN false; END IF;

  INSERT INTO public.booking_assignments
    (booking_id, worker_id, assigned_rate, assignment_status, assigned_by)
  VALUES (v_booking.id, v_worker.id, v_worker.rate, 'Assigned', NULL)
  ON CONFLICT (booking_id, worker_id)
  DO UPDATE SET assignment_status='Assigned', assigned_rate=EXCLUDED.assigned_rate,
                assigned_at=now(), assigned_by=NULL;

  UPDATE public.bookings
  SET assigned_worker_id = v_worker.id, status = 'Assigned'
  WHERE id = v_booking.id;
  RETURN true;
END;
$$;
REVOKE ALL ON FUNCTION public.auto_assign_customer_booking(uuid) FROM PUBLIC, anon, authenticated;

-- Recreate the public booking RPC with automatic assignment after the booking is saved.
CREATE OR REPLACE FUNCTION public.create_customer_booking(
  p_customer_name text, p_phone text, p_service text, p_area text,
  p_preferred_time text, p_details text, p_full_address text,
  p_landmark text, p_pincode text, p_booking_date date, p_booking_time time
)
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE v_booking_code text; v_phone_digits text; v_booking_id uuid;
BEGIN
  IF nullif(btrim(p_customer_name),'') IS NULL OR length(btrim(p_customer_name)) > 100 THEN RAISE EXCEPTION 'कृपया सही पूरा नाम भरें'; END IF;
  v_phone_digits := regexp_replace(coalesce(p_phone,''),'[^0-9]','','g');
  IF v_phone_digits !~ '^[0-9]{10}$' THEN RAISE EXCEPTION 'कृपया 10 अंकों का मोबाइल नंबर भरें'; END IF;
  IF nullif(btrim(p_service),'') IS NULL OR length(btrim(p_service)) > 100 THEN RAISE EXCEPTION 'कृपया सेवा चुनें'; END IF;
  IF nullif(btrim(p_area),'') IS NULL OR length(btrim(p_area)) > 200 THEN RAISE EXCEPTION 'कृपया शहर / इलाका भरें'; END IF;
  IF nullif(btrim(p_full_address),'') IS NULL OR length(btrim(p_full_address)) > 500 THEN RAISE EXCEPTION 'पूरा पता जरूरी है'; END IF;
  IF nullif(btrim(p_landmark),'') IS NULL OR length(btrim(p_landmark)) > 150 THEN RAISE EXCEPTION 'Landmark जरूरी है'; END IF;
  IF coalesce(p_pincode,'') !~ '^[0-9]{6}$' THEN RAISE EXCEPTION 'PIN Code 6 अंकों का होना चाहिए'; END IF;
  IF p_booking_date IS NULL OR p_booking_date < current_date THEN RAISE EXCEPTION 'बुकिंग की तारीख आज या भविष्य की होनी चाहिए'; END IF;
  IF p_booking_time IS NULL THEN RAISE EXCEPTION 'बुकिंग का समय चुनें'; END IF;
  IF nullif(btrim(p_details),'') IS NULL OR length(btrim(p_details)) > 1000 THEN RAISE EXCEPTION 'काम का विवरण जरूरी है'; END IF;

  INSERT INTO public.bookings (
    customer_name, phone, service, area, preferred_time, details,
    full_address, landmark, pincode, booking_date, booking_time
  ) VALUES (
    btrim(p_customer_name), btrim(p_phone), btrim(p_service), btrim(p_area),
    p_booking_date::text || ' ' || to_char(p_booking_time,'HH24:MI'),
    btrim(p_details), btrim(p_full_address), btrim(p_landmark),
    p_pincode, p_booking_date, p_booking_time
  ) RETURNING id, booking_code INTO v_booking_id, v_booking_code;

  PERFORM public.auto_assign_customer_booking(v_booking_id);
  RETURN v_booking_code;
END;
$$;
REVOKE ALL ON FUNCTION public.create_customer_booking(text,text,text,text,text,text,text,text,text,date,time) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.create_customer_booking(text,text,text,text,text,text,text,text,text,date,time) TO anon, authenticated;
REVOKE ALL ON FUNCTION public.create_customer_booking(text,text,text,text,text,text) FROM PUBLIC, anon, authenticated;

-- Public directory excludes phone, address and private worker account fields.
CREATE OR REPLACE FUNCTION public.get_public_available_workers()
RETURNS TABLE(worker_id uuid, worker_name text, skill text, experience text,
              service_area text, rate text, photo_url text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public
AS $$
  SELECT w.id, w.name, w.skill, w.experience, w.service_area, w.rate::text, w.photo_url
  FROM public.workers w
  WHERE w.status='Approved' AND w.availability='Available'
    AND w.online_preference=true
  ORDER BY w.name LIMIT 100;
$$;
REVOKE ALL ON FUNCTION public.get_public_available_workers() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_public_available_workers() TO anon, authenticated;

-- Booking-specific tracking reveals worker phone/photo/experience only to the customer
-- who supplies both the booking reference and matching phone number.
DROP FUNCTION IF EXISTS public.get_booking_tracking(text,text);
CREATE FUNCTION public.get_booking_tracking(p_booking_code text, p_phone text)
RETURNS TABLE (
  booking_status text, service text, service_area text, preferred_time text,
  booking_created_at timestamptz, assigned_worker_name text,
  assigned_worker_skill text, assigned_worker_rate text,
  assigned_worker_phone text, assigned_worker_experience text, assigned_worker_photo_url text
)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public
AS $$
  SELECT b.status::text, b.service::text, b.area::text, b.preferred_time::text,
         b.created_at, w.name::text, w.skill::text,
         COALESCE(a.assigned_rate,w.rate)::text, w.phone::text,
         w.experience::text, w.photo_url::text
  FROM public.bookings b
  LEFT JOIN public.workers w ON w.id=b.assigned_worker_id
  LEFT JOIN LATERAL (
    SELECT ba.assigned_rate FROM public.booking_assignments ba
    WHERE ba.booking_id=b.id AND ba.worker_id=w.id
      AND ba.assignment_status IN ('Assigned','Completed')
    ORDER BY ba.assigned_at DESC LIMIT 1
  ) a ON true
  WHERE upper(b.booking_code)=upper(btrim(p_booking_code))
    AND right(regexp_replace(COALESCE(b.phone,''),'[^0-9]','','g'),10)
        = right(regexp_replace(COALESCE(p_phone,''),'[^0-9]','','g'),10)
  LIMIT 1;
$$;
REVOKE ALL ON FUNCTION public.get_booking_tracking(text,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_booking_tracking(text,text) TO anon, authenticated;

-- Worker can update their own profile photo URL (a hosted image URL); never expose it with phone in directory.
CREATE OR REPLACE FUNCTION public.worker_update_photo_url(p_photo_url text)
RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Login required'; END IF;
  IF p_photo_url IS NOT NULL AND p_photo_url !~ '^https://[^[:space:]]+$' THEN
    RAISE EXCEPTION 'Photo must be a valid HTTPS image URL';
  END IF;
  UPDATE public.workers SET photo_url = nullif(btrim(p_photo_url),'')
  WHERE auth_user_id=auth.uid() AND status='Approved';
  IF NOT FOUND THEN RAISE EXCEPTION 'Approved worker profile not found'; END IF;
  RETURN true;
END;
$$;
REVOKE ALL ON FUNCTION public.worker_update_photo_url(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.worker_update_photo_url(text) TO authenticated;

SELECT p.oid::regprocedure AS function_signature,
       has_function_privilege('anon',p.oid,'EXECUTE') AS anon_can_execute,
       has_function_privilege('authenticated',p.oid,'EXECUTE') AS authenticated_can_execute
FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
WHERE n.nspname='public' AND p.proname IN
('create_customer_booking','worker_set_online','get_public_available_workers','get_booking_tracking','worker_update_photo_url')
ORDER BY p.proname;
