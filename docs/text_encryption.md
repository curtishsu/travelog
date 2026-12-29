# Text encryption

Trip text is encrypted by the web server before it is saved, and decrypted when its owner loads it.
Someone looking at the database sees `enc:v1:...` instead of the text.

## What it protects

- **Encrypted:** trip names, reflections, timezones, highlights, journal text, places and coordinates, tags,
  trip types, links, people and group names.
- **Still readable:** dates, day counts, favorites, locks, guest mode, account emails, and which trips share
  people or groups. A fingerprint column also shows when one user has saved the same tag or type twice.
- **Not covered here:** photo files.
- **Not protected against:** anyone who has both the database and `TEXT_ENCRYPTION_KEY`, which includes
  whoever runs the app. This is not end-to-end encryption.
- Database backups made before the converter ran still contain readable text until they expire.

## How it works

- `src/lib/encryption/row-encryption.ts` lists every encrypted column. Add new text columns there.
- `getSupabaseForRequest` returns a client that encrypts and decrypts automatically.
- Each user has their own key, derived from `TEXT_ENCRYPTION_KEY` and their user id.
- The database cannot filter or sort encrypted text. Do that after loading. The client throws if a query tries.
- Mobile apps use the web API with `Authorization: Bearer <Supabase access token>`. Never put the key in an app.

## Turning it on

Follow this order. Each step is safe while the previous version is still live.

1. Run `supabase/migrations/20261229000200_encrypted_text.sql` in the Supabase SQL editor.
2. Create a key with `openssl rand -base64 32`, and save it in a password manager.
3. Add it as `TEXT_ENCRYPTION_KEY` in Vercel for both Production and Preview, and in `.env.local`. Use the same value in both.
4. Deploy. The build fails if the key is missing or malformed, which leaves the previous version running.
5. Switch every mobile app to the web API. Older versions show `enc:v1:...` for anything saved from now on.
6. Save a small edit to a trip in the live app, so the converter can check that the keys match.
7. Take a database backup, then encrypt older trips:

   ```bash
   npm run encrypt:existing             # shows what would change
   npm run encrypt:existing -- --apply  # encrypts it
   ```

Going back to an older version of the app after step 4 would show encrypted text as `enc:v1:...`.
