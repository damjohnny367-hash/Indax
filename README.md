# Kaam Saathi

Kaam Saathi is a local customer-to-worker booking platform, starting in Katni, Madhya Pradesh.

## Current build
- Customer booking with database-generated human-readable Booking Reference Number
- Customer tracking using Booking Reference Number plus registered mobile number
- Worker registration and password login (no SMS OTP provider)
- Admin dashboard for booking and worker management
- Secure booking assignment, status updates, booking-specific worker rates and in-app notifications

## Configuration
The frontend uses the Supabase project URL and public publishable key. Never put a Supabase `service_role` or secret key in browser code.

## Database setup — important
- The current Supabase database has already been configured through individually applied and verified migrations. Do not rerun setup scripts wholesale.
- `supabase/security_diagnostics.sql` is for read-only checks.
- Do NOT run `supabase/combined_final_setup.sql`: it is a historical, malformed combined script with stale UUID notification functions and a broken customer-booking section. It is retained for audit history only.
- Do NOT run `supabase/final_database_setup.sql`, `supabase/remaining_setup.sql`, `supabase/booking_notifications.sql`, `supabase/worker_password_login.sql`, `supabase/admin_notifications_fix.sql`, or `supabase/admin_reject_assignment_cleanup.sql`; these are superseded legacy scripts and can restore outdated RPC signatures or logic.
- Do NOT run deprecated `supabase/worker_booking_status.sql` or `supabase/worker_login_security.sql`.
- Current, individually scoped migrations include `customer_booking_tracking.sql`, `create_customer_booking_rpc.sql`, `remove_legacy_uuid_tracking_rpcs.sql`, `admin_worker_assignment_rpc.sql`, `admin_booking_terminal_status_guard.sql`, `worker_assigned_bookings_rpc.sql`, `worker_availability_guard.sql`, and `worker_completion_availability_sync.sql`. Apply only a specific migration when a corresponding database change is intentionally needed; do not rerun them as a batch.
- For a new database, prepare and review a fresh ordered setup script before applying anything.
- The existing Auth admin account and matching `public.admin_users` row must remain in place. SQL setup does not create an admin account.

## Deployment
Do not deploy intermediate changes. Complete database checks and customer/worker/admin end-to-end tests first, then perform one final Netlify deployment from the approved branch. Do not merge or deploy without explicit approval.

## Business rules
- No platform commission/service charge for now.
- Workers set their own rates; admin reviews registrations and approves workers.
- Launch in Katni first, then expand across Madhya Pradesh.
