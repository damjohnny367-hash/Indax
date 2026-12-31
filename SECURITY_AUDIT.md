# Kaam Saathi — Security Audit (updated 2026-12-28)

## Scope
Static review of the development branch plus the Supabase diagnostic results supplied during this project. The live Supabase database was not queried directly by this audit. Database state is confirmed only to the extent of the SQL results shared by the project owner.

## Frontend findings
- Customer and worker forms use the Supabase public/publishable key; no service-role key is present in browser code.
- Customer booking calls `create_customer_booking`; the database generates and returns a human-readable Booking Reference Number.
- Customer tracking and notification lookup require both the Booking Reference Number and registered mobile number.
- Worker login uses Supabase Email + Password Auth with a synthetic email derived from the last 10 digits of the worker's phone number. No SMS OTP provider is required.
- Worker dashboard loads the worker profile by `auth_user_id`, checks Approved status, and reads assigned work through `get_worker_assigned_bookings`.
- Admin dashboard checks `admin_users` in the browser, but this is only a UI gate. Database RLS and admin-only RPC checks are the authorization boundary.
- `/admin` rewrites to `/admin.html`; `admin/index.html` is present as an alternate route copy and must remain synchronized.

## Database findings reported during project testing
- RLS was reported enabled on all eight application tables: `admin_notifications`, `admin_users`, `booking_assignments`, `booking_notifications`, `booking_status_history`, `bookings`, `customer_reviews`, and `workers`.
- Reported public table privileges are limited to INSERT on `bookings` and `workers`; RLS policies further constrain those inserts.
- Reported policies restrict admin reads/updates and allow workers to read their own profile and assigned bookings when Approved.
- The old UUID-only overloads `get_booking_tracking(uuid)` and `get_customer_booking_notifications(uuid)` were dropped. The current text/text functions require Booking Reference Number and mobile number.
- The reported RPC permission audit showed the intended client access: customer booking creation and customer tracking/notification lookups are executable by anon/authenticated; admin/worker RPCs are authenticated-only; PUBLIC execute was false for all checked RPCs.
- These findings are based on results supplied in chat, not an independent live database connection. Re-run read-only diagnostics before release if the database has changed.

## Current database files — do not confuse legacy and current scripts
- `supabase/combined_final_setup.sql`: current combined setup reference, already run in the current Supabase project.
- `supabase/create_customer_booking_rpc.sql`, `supabase/worker_assigned_bookings_rpc.sql`, `supabase/admin_booking_terminal_status_guard.sql`, `supabase/admin_reject_assignment_cleanup.sql`, and other focused migration files: use only when the relevant change is specifically needed and after checking current database state.
- `supabase/security_diagnostics.sql`: read-only diagnostics.
- `supabase/final_database_setup.sql`: OBSOLETE — DO NOT RUN. It contains legacy UUID-only tracking functions and older worker status handling and does not represent the current database/frontend contract.
- `supabase/worker_booking_status.sql` and `supabase/worker_login_security.sql`: deprecated; do not run.

## Remaining release gates
1. Complete an end-to-end Admin assignment test on the final deployed code.
2. Complete worker login, assigned booking visibility, booking-specific rate, In Progress and Completed tests.
3. Verify completion changes the assignment row to Completed and worker availability returns to Available.
4. Confirm customer tracking still works after assignment and status updates.
5. Confirm no platform fee/commission has been introduced.
6. Keep the current single-final-deployment plan. Do not deploy intermediate changes.

