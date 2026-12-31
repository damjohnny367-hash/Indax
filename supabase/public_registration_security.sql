-- Kaam Saathi: public registration hardening
-- Run once in Supabase SQL Editor before public launch.
-- Public visitors may submit requests/applications, but cannot self-approve,
-- mark themselves available, or attach an Auth account to a worker profile.

DROP POLICY IF EXISTS "Public can submit bookings" ON public.bookings;
CREATE POLICY "Public can submit bookings"
ON public.bookings
FOR INSERT
TO anon, authenticated
WITH CHECK (
  COALESCE(status, 'Pending') = 'Pending'
  AND assigned_worker_id IS NULL
  AND tracking_id IS NOT NULL
);

DROP POLICY IF EXISTS "Public can register workers" ON public.workers;
CREATE POLICY "Public can register workers"
ON public.workers
FOR INSERT
TO anon, authenticated
WITH CHECK (
  COALESCE(status, 'Pending') = 'Pending'
  AND COALESCE(availability, 'Unavailable') = 'Unavailable'
  AND auth_user_id IS NULL
);

-- Confirm the two public INSERT policies now have restrictive checks.
SELECT tablename, policyname, roles, cmd, with_check
FROM pg_policies
WHERE schemaname = 'public'
  AND tablename IN ('bookings', 'workers')
  AND policyname IN ('Public can submit bookings', 'Public can register workers')
ORDER BY tablename, policyname;
