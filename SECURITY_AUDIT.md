# Kaam Saathi — Security Audit (2026-12-24)

## Scope
Static review of the Development Branch frontend and SQL files. The live Supabase database was not queried or changed during this review.

## Frontend findings
- Customer and worker forms use the Supabase publishable key; no service-role key is present in browser code.
- Customer booking creates a UUID tracking token and displays it after successful insertion.
- Customer tracking reads a limited field set through `get_booking_tracking`; phone and customer details are not returned.
- Worker login uses Supabase Email + Password Auth with a synthetic email derived from the last 10 digits of the worker's phone number. No SMS OTP provider is required.
- Worker dashboard loads a worker profile by `auth_user_id` and checks that the profile is Approved.
- Admin dashboard checks `admin_users` in the browser, but this check is only a UI gate. Database RLS must remain the real authorization boundary.
- `/admin` rewrites to `/admin.html`; `admin/index.html` is synchronized with the main admin page to avoid stale alternate content.

## SQL files on the Development Branch
- `customer_booking_tracking.sql`: tracking UUID and limited public tracking RPC.
- `worker_password_login.sql`: Auth-user mapping, worker SELECT policies, worker status RPC and worker notifications authorization.
- `booking_notifications.sql`: notification table, triggers and customer/worker/admin notification RPCs.
- `public_registration_security.sql`: restricts public booking inserts to Pending/unassigned and worker registrations to Pending/Unavailable with no Auth-user link.
- `worker_booking_status.sql` and `worker_login_security.sql`: explicitly marked deprecated; do not run them.

## Important deployment gate
The database has not been verified as part of this static review. Before public launch, confirm in Supabase that:
1. The current public INSERT policies are the hardened versions from `public_registration_security.sql`.
2. No additional permissive INSERT policies bypass those checks.
3. Only admins can read/update bookings and worker records, except workers can read their own profile and assigned bookings.
4. `admin_users` cannot be modified by ordinary users.
5. The required RPCs exist and have the intended grants.

Do not deploy until the database checks and end-to-end tests pass.

## Consolidated database setup
- `supabase/final_database_setup.sql` now combines assignment support, customer tracking, worker password-login mapping, notification/status functions, and public INSERT hardening in one ordered script.
- The script does not create Auth users or modify admin membership.
- It is committed on the Development Branch only. It has not been executed against the live Supabase database.
- Before execution, run the read-only diagnostics and review current policies. After execution, review all returned policy rows and verify admin-only read/update policies remain correct.
