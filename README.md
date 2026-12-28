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
- The active, current setup reference is `supabase/combined_final_setup.sql`. It is already installed in the current Supabase project; do not rerun it unless a specific migration requires it.
- Use `supabase/security_diagnostics.sql` for read-only checks.
- Do NOT run `supabase/final_database_setup.sql`: it is an obsolete legacy script. It uses UUID-only customer tracking and older worker-status logic and is not compatible with the current frontend/RPC design.
- Do NOT run deprecated `supabase/worker_booking_status.sql` or `supabase/worker_login_security.sql`.
- For a new database, review the current standalone migration files and current schema before applying anything. Do not blindly run old setup files.
- The existing Auth admin account and matching `public.admin_users` row must remain in place. SQL setup does not create an admin account.

## Deployment
Do not deploy intermediate changes. Complete database checks and customer/worker/admin end-to-end tests first, then perform one final Netlify deployment from the approved branch. Do not merge or deploy without explicit approval.

## Business rules
- No platform commission/service charge for now.
- Workers set their own rates; admin reviews registrations and approves workers.
- Launch in Katni first, then expand across Madhya Pradesh.
