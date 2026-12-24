# Kaam Saathi

Kaam Saathi is a local customer-to-worker booking platform, starting in Katni, Madhya Pradesh.

## Current build
- Customer work-request form with private tracking UUID
- Worker registration and password login (no SMS OTP provider)
- Admin dashboard for booking and worker management
- Booking assignment, status updates and in-app notifications
- Supabase-backed data submission and role-based access policies

## Configuration
The frontend uses the Supabase project URL and public publishable key. Never put a Supabase `service_role` or secret key in browser code.

## Database setup for final release
1. Run `supabase/security_diagnostics.sql` first and review the results.
2. After review, run `supabase/final_database_setup.sql` as the consolidated setup script. It includes assignment support, customer tracking, worker password-login mapping, status/notification functions, and hardened public INSERT policies.
3. Verify the final SELECT output and review the RLS policy expressions. The script does not create Auth users or change `admin_users` membership.
4. Do not run deprecated `worker_booking_status.sql` or `worker_login_security.sql`.
5. Confirm the existing admin-only read/update policies remain in place. The admin page's UI check is not a substitute for database RLS.

## Deployment
Do not deploy intermediate changes. Complete the database checks and customer/worker/admin test checklist first, then perform one final Netlify deployment from the approved branch.

## Business rules
- No platform commission/service charge for now.
- Workers set their own rates; admin reviews registrations and approves workers.
- Launch in Katni first, then expand across Madhya Pradesh.

## Important
Before public launch, verify the exact Supabase table columns, RLS policies, RPC grants and triggers. The admin page requires an existing Supabase Auth admin account and matching `public.admin_users` row.
