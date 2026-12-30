# Kaam Saathi — Final Test Checklist

Run code review and database checks on the development branch/current Supabase project. Do not deploy during preparation. The current live Netlify site may not contain the latest branch code.

## Database checks
- [x] RLS enabled on the reviewed application tables (verified from results supplied by project owner).
- [x] Public INSERT policies constrain new bookings to Pending/unassigned and new workers to Pending/Unavailable with no Auth-user link (verified from shared policy results).
- [x] Admin-only read/update policies and worker own-profile/assigned-booking SELECT policies reviewed.
- [x] Customer tracking requires both Booking Reference Number and registered mobile number.
- [x] Legacy UUID-based tracking/notification overloads retained for compatibility; text/text reference-number overloads are used by the current website.
- [x] RPC execute permissions checked: customer creation/tracking functions are anon/authenticated; admin/worker functions authenticated-only; PUBLIC execute false.
- [x] Customer booking creation, tracking lookup and booking-created notification tested successfully in Supabase.
- [ ] Apply `supabase/customer_input_tracking_hardening.sql` once before final release; it adds server-side length checks and rejects invalid/empty tracking inputs.
- [ ] Re-run read-only `supabase/security_diagnostics.sql` immediately before final release and review any changed results.

## Customer flow
- [x] Create a test booking; database returns a human-readable Booking Reference Number.
- [x] Retrieve the test booking using Booking Reference Number plus mobile number.
- [x] Confirm booking-created notification is returned.
- [ ] Test customer tracking in the final deployed website.
- [ ] Confirm tracking shows no private phone/customer details.
- [ ] Test invalid reference/mobile combination and confirm a clear not-found result.
- [ ] Test empty/invalid tracking inputs after applying the hardening migration.

## Worker flow
- [x] Worker dashboard code uses authenticated worker profile lookup and Approved status check.
- [x] Worker dashboard code calls `get_worker_assigned_bookings` and displays booking-specific assigned rate.
- [ ] Sign in through the final deployed Worker Panel with the linked Approved worker account.
- [ ] Confirm the worker sees only bookings assigned to their profile.
- [ ] Confirm the assigned rate is displayed correctly.
- [ ] Move an eligible booking to In Progress and then Completed.
- [ ] Confirm worker cannot update another worker's booking or set arbitrary status.
- [ ] Confirm completion marks the assignment Completed and worker availability returns to Available.
- [ ] Confirm worker notifications show only their assigned booking updates.

## Admin flow
- [x] Admin UI code uses the secure assignment RPC and status RPC.
- [x] Admin status RPC terminal-state guard and rejection assignment cleanup migrations were applied and verified by supplied SQL results.
- [ ] Sign in through the final deployed Admin Panel with the existing admin account.
- [ ] Assign an Approved + Available worker to a test booking.
- [ ] Confirm assignment row, booking status, worker and assigned rate in Supabase.
- [ ] Complete an assigned booking from Admin and confirm worker availability returns to Available.
- [ ] Confirm assignment and status changes create notifications.
- [ ] Confirm admin can search/filter bookings and workers.
- [ ] Confirm `/admin` opens the same dashboard as `/admin.html`.

## Business rules and final release
- [x] No platform fee or commission is included in the current project requirements/code review.
- [ ] Confirm worker-entered rates and booking-specific assigned rates are shown correctly after assignment.
- [ ] Complete all remaining end-to-end checks before one final Netlify deployment.
- [ ] Do not merge or deploy without explicit approval.

## Legacy SQL warning
Do NOT run `supabase/final_database_setup.sql`. It is obsolete and contains old UUID-only tracking and older worker status logic. The current Supabase project already has `supabase/combined_final_setup.sql` installed plus subsequent focused migrations. Do not rerun the combined script just to repeat tests.
