-- Kaam Saathi: worker assignment support
-- Run once in Supabase SQL Editor before uploading the updated website.
ALTER TABLE public.bookings
ADD COLUMN IF NOT EXISTS assigned_worker_id uuid
REFERENCES public.workers(id) ON DELETE SET NULL;
