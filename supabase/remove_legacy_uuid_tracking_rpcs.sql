-- Kaam Saathi: remove legacy customer tracking RPCs that accepted only a UUID.
-- The current customer page uses booking reference + registered phone number.
-- No current frontend code calls these legacy UUID overloads.
-- Run once in Supabase SQL Editor before final deployment.

DROP FUNCTION IF EXISTS public.get_booking_tracking(uuid);
DROP FUNCTION IF EXISTS public.get_customer_booking_notifications(uuid);

-- Verify only the phone-verified text overloads remain.
SELECT
  p.oid::regprocedure AS function_signature,
  p.prosecdef AS security_definer,
  has_function_privilege('anon', p.oid, 'EXECUTE') AS anon_can_execute,
  has_function_privilege('authenticated', p.oid, 'EXECUTE') AS authenticated_can_execute,
  EXISTS (
    SELECT 1
    FROM aclexplode(COALESCE(p.proacl, acldefault('f', p.proowner))) acl
    WHERE acl.grantee = 0 AND acl.privilege_type = 'EXECUTE'
  ) AS public_role_can_execute
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'public'
  AND p.proname IN ('get_booking_tracking', 'get_customer_booking_notifications')
ORDER BY p.proname, p.oid::regprocedure::text;
