-- KAAM SAATHI: secure Worker assigned-bookings RPC with booking-specific rate
-- Returns only bookings assigned to the authenticated, approved worker.
-- The assigned rate comes from booking_assignments, with workers.rate as fallback.

CREATE OR REPLACE FUNCTION public.get_worker_assigned_bookings()
RETURNS TABLE (
  id uuid,
  created_at timestamptz,
  customer_name text,
  phone text,
  service text,
  area text,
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
  SELECT
    b.id,
    b.created_at,
    b.customer_name,
    b.phone,
    b.service,
    b.area,
    b.preferred_time,
    b.details,
    b.status::text,
    COALESCE(a.assigned_rate, w.rate)::text AS assigned_rate
  FROM public.bookings b
  JOIN public.workers w
    ON w.id = b.assigned_worker_id
  LEFT JOIN LATERAL (
    SELECT ba.assigned_rate
    FROM public.booking_assignments ba
    WHERE ba.booking_id = b.id
      AND ba.worker_id = w.id
      AND ba.assignment_status IN ('Assigned', 'Completed')
    ORDER BY ba.assigned_at DESC
    LIMIT 1
  ) a ON true
  WHERE auth.uid() IS NOT NULL
    AND w.auth_user_id = auth.uid()
    AND w.status = 'Approved'
  ORDER BY b.created_at DESC
  LIMIT 100;
$function$;

REVOKE ALL ON FUNCTION public.get_worker_assigned_bookings()
FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_worker_assigned_bookings()
TO authenticated;

SELECT
  p.oid::regprocedure AS function_signature,
  p.prosecdef AS security_definer,
  p.proacl AS permissions
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'public'
  AND p.proname = 'get_worker_assigned_bookings';
