-- Kaam Saathi: prevent marking a worker Available while an active assignment exists.
-- Safe to re-run. Does not change existing worker or booking rows.

CREATE OR REPLACE FUNCTION public.guard_worker_availability_update()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $function$
BEGIN
  IF NEW.availability = 'Available' THEN
    IF NEW.status IS DISTINCT FROM 'Approved' THEN
      RAISE EXCEPTION 'Only approved workers can be marked Available';
    END IF;

    IF EXISTS (
      SELECT 1
      FROM public.booking_assignments a
      WHERE a.worker_id = NEW.id
        AND a.assignment_status = 'Assigned'
    ) THEN
      RAISE EXCEPTION 'Worker has an active assignment and cannot be marked Available';
    END IF;
  END IF;

  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS guard_worker_availability_before_update ON public.workers;
CREATE TRIGGER guard_worker_availability_before_update
BEFORE UPDATE OF availability, status ON public.workers
FOR EACH ROW
EXECUTE FUNCTION public.guard_worker_availability_update();

-- Verify trigger installation.
SELECT
  t.tgname AS trigger_name,
  t.tgenabled AS enabled
FROM pg_trigger t
JOIN pg_class c ON c.oid = t.tgrelid
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'public'
  AND c.relname = 'workers'
  AND t.tgname = 'guard_worker_availability_before_update'
  AND NOT t.tgisinternal;
