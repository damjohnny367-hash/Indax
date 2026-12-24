# Kaam Saathi

Kaam Saathi is a local customer-to-worker booking platform, starting in Katni, Madhya Pradesh.

## Current build
- Customer work-request form
- Worker registration form
- Supabase-backed data submission
- Admin page for reviewing requests and worker registrations

## Configuration
The frontend uses the Supabase project URL and public publishable key. Never put a Supabase `service_role` or secret key in browser code.

## Database security before public launch
- Run `supabase/public_registration_security.sql` in Supabase SQL Editor. It prevents public users from self-approving worker profiles, setting availability, or linking an Auth user during registration.
- Keep the existing admin-only read/update policies and worker `auth_user_id` policies in place.

## Deployment
Connect this repository to Netlify and set the publish directory to `/` (repository root). Netlify can build/deploy from GitHub automatically after each commit.

## Business rules
- No platform commission/service charge for now.
- Workers set their own rates; admin reviews registrations.
- Launch in Katni first, then expand across Madhya Pradesh.

## Important
Before public launch, verify the exact Supabase table columns and RLS policies. The admin page requires an existing Supabase Auth admin account and matching `public.admin_users` row.