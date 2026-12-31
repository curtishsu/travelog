# Travelog for iOS

Native SwiftUI app. It uses the same Supabase project as the web app, so the same trips show up in both. The folder, Xcode project and bundle ID still use the earlier name, Passport.

## Run it

1. Copy `Config/Secrets.example.xcconfig` to `Config/Secrets.xcconfig` and fill in the Supabase and Mapbox values. They are already in the env files for the web and Expo apps. Set `WEB_APP_HOST` to the deployed web app's address, without `https://`. Git ignores this file, so your keys stay on your Mac.
2. Open `Passport.xcodeproj` in Xcode 16 or later. Xcode downloads the Supabase and Mapbox packages the first time.
3. Pick an iPhone simulator and press Run. To run on your own phone, first choose your team under Signing & Capabilities.

## What's here

- **Journal:** trips, search, and trip details with photos
- **Globe:** visited countries or city pins, colored by year or trip type
- **Timeline:** plays your travels back on a globe, from the Globe tab
- **Settings:** Guest Mode, trip groups and people, and sign out
- **Stats:** totals, most visited places, trip types, hashtags, companions and trends
- **Editing:** create, edit and delete trips, days, places, photos and companions, or add several past trips at once
- **Filters:** by date, trip type, group, person or favorites, in the Journal and on the Globe

Trips are read and changed through the web app's API, because only its server can encrypt and decrypt journal text. Without `WEB_APP_HOST`, the app reads trips straight from Supabase, where encrypted text can't be shown, and editing is off.

In Guest Mode, `TripStore` removes locked content before any screen sees it. Turning Guest Mode off needs the account password, which the web app checks.

All journal reads and writes go through `Passport/Data/TripRepository.swift`.

## Saved on the phone

The app keeps the last loaded trips, companions, the Guest Mode setting and recently viewed photos so it opens quickly. iOS encrypts these files while the phone is locked, trips stay out of backups, and everything is deleted on sign-out.

## Timings

In Console, filter by category `performance` to see how long loading and the globe take. These logs hold durations and sizes only.
