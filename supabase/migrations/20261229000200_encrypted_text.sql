-- Prepares the database for text that the web server encrypts before saving.
-- Safe to run before the matching app version is deployed: the current app keeps working.

-- Keyed fingerprints keep names, tags and types unique without revealing them.
alter table public.trips add column if not exists text_hash text;
alter table public.trip_groups add column if not exists text_hash text;
alter table public.people add column if not exists text_hash text;
alter table public.trip_day_hashtags add column if not exists text_hash text;
alter table public.trip_types add column if not exists text_hash text;

create unique index if not exists trips_user_id_text_hash_unique
  on public.trips (user_id, text_hash);
create unique index if not exists trip_groups_user_id_text_hash_unique
  on public.trip_groups (user_id, text_hash);
create unique index if not exists people_user_id_text_hash_unique
  on public.people (user_id, text_hash);
create unique index if not exists trip_day_hashtags_day_text_hash_unique
  on public.trip_day_hashtags (trip_day_id, text_hash);
create unique index if not exists trip_types_trip_text_hash_unique
  on public.trip_types (trip_id, text_hash);

-- Encrypted text is longer and mixed case. The web API checks these rules before encrypting.
alter table public.trip_groups drop constraint if exists trip_groups_name_length;
alter table public.people drop constraint if exists people_first_name_length;
alter table public.people drop constraint if exists people_last_name_length;
alter table public.trip_day_hashtags drop constraint if exists trip_day_hashtag_lowercase;
alter table public.trip_types drop constraint if exists trip_type_lowercase;

-- Coordinates reveal a place as clearly as its name, so they are encrypted together in one column.
alter table public.trip_locations add column if not exists coordinates text;
alter table public.trip_locations alter column lat drop not null;
alter table public.trip_locations alter column lng drop not null;

comment on column public.trip_locations.coordinates is 'Encrypted [lat, lng]. lat and lng are null when this is set.';
