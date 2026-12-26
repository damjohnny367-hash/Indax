# Kaam Saathi — Final Test Checklist

Run these checks on the Development Branch after the database setup is confirmed. Do not deploy during testing.

## Database checks
- [ ] Run the read-only `supabase/security_diagnostics.sql` and inspect every result.
- [ ] Confirm RLS is enabled on `bookings`, `workers`, `admin_users`, and `booking_notifications`.
- [ ] Confirm public INSERT policies contain the hardening checks from `supabase/public_registration_security.sql`.
- [ ] Confirm there is no second permissive public INSERT policy that bypasses those checks.
- [ ] Confirm admin read/update policies check membership in `admin_users`.
- [ ] Confirm worker SELECT policies use `workers.auth_user_id = auth.uid()` and only expose assigned bookings for Approved workers.
- [ ] Confirm public tracking and customer notification RPCs return only the fields intended for customers.
- [ ] Confirm worker status RPC accepts only In Progress / Completed for that worker's assigned booking.
- [ ] Confirm `admin_update_booking_status` is Admin-only and completing a booking marks its assignment Completed.
- [ ] Confirm notification triggers and all five RPCs exist with expected grants.

## Customer flow
- [ ] Submit a test booking; confirm it is stored with Pending status and a tracking UUID.
- [ ] Copy the tracking UUID and retrieve the booking through the tracking form.
- [ ] Confirm customer tracking does not show phone number or private details.
- [ ] Confirm booking-created notification appears.
- [ ] Try an invalid tracking UUID; confirm a clear not-found message.

## Worker flow
- [ ] Confirm the worker Auth account is linked to the correct worker row using auth_user_id.
- [ ] Sign in with the worker's phone number and password.
- [ ] Confirm Pending / Rejected workers cannot access assigned work.
- [ ] Confirm Approved worker sees only bookings assigned to their profile.
- [ ] Confirm worker can move an eligible booking to In Progress and then Completed.
- [ ] Confirm worker cannot update another worker's booking or set arbitrary status.
- [ ] Confirm worker notification list shows only their assigned booking updates.

## Admin flow
- [ ] Sign in with the existing admin account.
- [ ] Confirm non-admin authenticated users cannot read admin data even if they open admin.html.
- [ ] Approve / reject a worker and change availability.
- [ ] Assign an Approved + Available worker to a booking.
- [ ] Complete an assigned booking from Admin and confirm worker availability returns to Available.
- [ ] Confirm assignment and status changes create notifications.
- [ ] Confirm admin can search and filter bookings and workers.
- [ ] Confirm /admin opens the same dashboard as /admin.html.

## Business rules and final release
- [ ] Confirm no platform fee or commission is added.
- [ ] Confirm worker-entered rates remain visible to admin and customer after assignment.
- [ ] Complete all checks before one final Netlify deployment.
- [ ] Do not deploy intermediate changes; preserve the single final deployment plan.
