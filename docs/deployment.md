# Deployment Guide

This document covers the recommended process for deploying Passport to production using Supabase (database, auth, storage) and Vercel (Next.js app hosting).

## 1. Supabase setup

1. Create a new Supabase project and note the **Project URL**, **anon key**, and **service role key**.
2. Clone the project repository locally and install dependencies:
   ```bash
   npm install
   ```
3. Run database migrations from the root of the project:
   ```bash
   npx supabase login
   npx supabase link --project-ref <your-project-ref>
   npx supabase db push
   ```
4. The migrations create a **private** storage bucket named `photos` with rules that limit each user to their own folder. If the bucket already exists, turn off **Public bucket** in its settings (see [Making an existing bucket private](#making-an-existing-bucket-private)). The photo upload flow expects the following folder structure:
   ```
   photos/{userId}/{tripId}/{tripDayId}/full/<uuid>.<ext>
   photos/{userId}/{tripId}/{tripDayId}/thumb/<uuid>.jpg
   ```
5. (Optional) Enable image resizing on the bucket if you want automatic thumbnail generation. The current implementation produces thumbnails client-side, but resizing can be offloaded to Supabase Edge Functions if desired.

### Making an existing bucket private

The app saves each photo's permanent storage URL and swaps it for a signed link that lasts one hour when a signed-in owner loads a trip. For a project whose `photos` bucket is still public, do these in order so photos keep loading:

1. In the Supabase SQL editor, run `supabase/migrations/20261229000100_private_photo_storage.sql`. It is safe to run again.
2. In the SQL editor, check that every photo is stored in its owner's folder. This should return 0; any photo it counts would stop loading.
   ```sql
   select count(*)
   from public.photos p
   join public.trips t on t.id = p.trip_id
   cross join lateral unnest(array[p.full_url, p.thumbnail_url]) as url
   where url like '%/storage/v1/object/public/photos/%'
     and split_part(split_part(url, '/object/public/photos/', 2), '/', 1) <> t.user_id::text;
   ```
3. Deploy the app, and update any mobile builds in use.
4. In Supabase, open Storage, edit the `photos` bucket and turn off **Public bucket**. Copies of public links cached by the CDN can keep working for up to about an hour.

To undo step 4, turn **Public bucket** back on.

## 2. Environment variables

Create a `.env.local` file for local development and configure the following keys:

```
SUPABASE_URL=<project-url>
SUPABASE_ANON_KEY=<anon-key>
SUPABASE_SERVICE_ROLE_KEY=<service-role-key>
TEXT_ENCRYPTION_KEY=<output of: openssl rand -base64 32>

NEXT_PUBLIC_SUPABASE_URL=<project-url>
NEXT_PUBLIC_SUPABASE_ANON_KEY=<anon-key>
NEXT_PUBLIC_MAPBOX_TOKEN=<mapbox-public-token>
MAPBOX_TOKEN=<mapbox-secret-token-or-same-as-public>
```

For production deployments (Vercel), add the same variables to the project settings. **Never expose the service role key to the browser**—it is only used in API routes and runs on the server.

`TEXT_ENCRYPTION_KEY` encrypts everyone's trip text. Keep a copy in a password manager and never change it: without it, saved text cannot be recovered. See [text_encryption.md](text_encryption.md).

## 3. Mapbox configuration

1. Create a Mapbox account and generate an access token.
2. Add the token to both `NEXT_PUBLIC_MAPBOX_TOKEN` (client-side globe view) and `MAPBOX_TOKEN` if server-side access is also required in the future.
3. Ensure the token has permissions for Maps API usage.

## 4. Deploying to Vercel

1. Push the repository to GitHub (or another Git provider supported by Vercel).
2. In Vercel, **Import Project** and select the repository.
3. Set the environment variables listed above in the Vercel dashboard.
4. Use the default build command (`npm run build`) and output directory (`.next`).
5. Deploy. Subsequent pushes to the configured branches will trigger the CI workflow (`.github/workflows/ci.yml`) and new Vercel deployments.

## 5. Post-deployment checklist

- Confirm that Supabase Row Level Security policies are enabled and that you can create/read/update/delete data only for the authenticated user.
- Test photo uploads and deletions to ensure storage objects are created and removed correctly.
- Visit `/map` and `/stats` to verify Mapbox rendering and stats aggregation.
- Review CI results on GitHub Actions to ensure linting and tests pass before approving pull requests.

