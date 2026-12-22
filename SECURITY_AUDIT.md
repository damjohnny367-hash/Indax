# Kaam Saathi — Security Audit (2026-12-22)

## Scope
Static review of the repository's frontend files only. The Supabase database, Auth users, grants, and Row Level Security (RLS) policies were not queried or changed during this review.

## Verified frontend behavior
- `index.html` creates a Supabase client with the project URL and a publishable key. A publishable key is intended for browser use; never put a `service_role` or secret key in frontend code.
- Customer requests are inserted into `public.bookings`.
- Worker registrations are inserted into `public.workers`; the browser submits `status: "Pending"` and `availability: "Unavailable"`.
- `admin.html` authenticates with Supabase Auth `signInWithPassword`, then checks for a matching `public.admin_users.user_id` row.
- The admin page reads bookings/workers and updates their status/availability after the browser-side admin check.
- `admin.html` and `admin/index.html` are identical.
- Netlify publishes the repository root and rewrites `/admin` to `/admin.html`.

## Important security gap — database authorization is unverified
The browser-side `isAdmin()` check and hidden dashboard are not a security boundary. Anyone can call Supabase APIs directly. Supabase RLS and SQL grants must independently enforce who can insert, read, and update each table.

The repository currently contains no SQL migration or policy file. Therefore this audit cannot confirm that:
1. anonymous visitors can insert only valid customer requests and worker applications;
2. anonymous visitors cannot read bookings or worker personal data;
3. only authenticated users listed in `admin_users` can read or update bookings/workers;
4. public worker registration cannot self-assign an approved status or availability;
5. ordinary authenticated users cannot grant themselves admin access.

## Required database checks before public launch
In Supabase SQL Editor, inspect the actual columns, table grants, RLS status, and existing policies for `public.bookings`, `public.workers`, and `public.admin_users`. Do not apply guessed policies until the actual schema and current policies are checked.

Expected access model:
- `bookings`: public insert only; no public select/update/delete; admin-only select/update.
- `workers`: public insert only; no public select/update/delete; admin-only select/update.
- `admin_users`: authenticated user may read only their own membership row; only a trusted project owner/admin provisions admin membership. No public insert/update/delete.
- Restrict insertable columns so public worker applications cannot set `status` or `availability`; let database defaults set Pending/Unavailable.
- Enforce admin checks inside RLS policies, not only in JavaScript.

## Current result
**Frontend review completed. Database security is NOT verified and the app should not be treated as production-secure until the checks above pass.** No database policy, credential, or user record was changed by this audit.
