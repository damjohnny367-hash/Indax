-- Kaam Saathi: worker OTP login and assigned-booking access
-- Run once in Supabase SQL Editor after enabling Phone Auth / SMS provider.
-- Workers can read only their own worker row and bookings assigned to that row.
-- Admin policies remain unchanged.

DROP POLICY IF EXISTS "Workers can view own profile" ON public.workers;
CREATE POLICY "Workers can view own profile"
ON public.workers
FOR SELECT
TO authenticated
USING (
  right(regexp_replace(coalesce(phone, ''), '[^0-9]', '', 'g'), 10) =
  right(regexp_replace(coalesce(auth.jwt() ->> 'phone', ''), '[^0-9]', '', 'g'), 10)
  AND length(right(regexp_replace(coalesce(auth.jwt() ->> 'phone', ''), '[^0-9]', '', 'g'), 10)) = 10
);

DROP POLICY IF EXISTS "Workers can view assigned bookings" ON public.bookings;
CREATE POLICY "Workers can view assigned bookings"
ON public.bookings
FOR SELECT
TO authenticated
USING (
  assigned_worker_id IN (
    SELECT w.id
    FROM public.workers AS w
    WHERE right(regexp_replace(coalesce(w.phone, ''), '[^0-9]', '', 'g'), 10) =
          right(regexp_replace(coalesce(auth.jwt() ->> 'phone', ''), '[^0-9]', '', 'g'), 10)
      AND length(right(regexp_replace(coalesce(auth.jwt() ->> 'phone', ''), '[^0-9]', '', 'g'), 10)) = 10
  )
);

-- Verify policy definitions.
SELECT tablename, policyname, roles, cmd
FROM pg_policies
WHERE schemaname = 'public'
  AND tablename IN ('workers', 'bookings')
ORDER BY tablename, policyname;
