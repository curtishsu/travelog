-- Limit files in the photos bucket to the signed-in user whose id is the first folder in the path.
-- This does not change an existing bucket's "public" flag: see docs/deployment.md for the switch.

insert into storage.buckets (id, name, public)
values ('photos', 'photos', false)
on conflict (id) do nothing;

drop policy if exists "Photo files stay with their owner" on storage.objects;
drop policy if exists "Users view their photo files" on storage.objects;
drop policy if exists "Users upload their photo files" on storage.objects;
drop policy if exists "Users delete their photo files" on storage.objects;

-- Restrictive: also narrows any broader policy that was added by hand in the dashboard.
create policy "Photo files stay with their owner"
  on storage.objects
  as restrictive
  for all
  using (bucket_id <> 'photos' or (storage.foldername(name))[1] = (select auth.uid())::text)
  with check (bucket_id <> 'photos' or (storage.foldername(name))[1] = (select auth.uid())::text);

create policy "Users view their photo files"
  on storage.objects
  for select
  to authenticated
  using (bucket_id = 'photos' and (storage.foldername(name))[1] = (select auth.uid())::text);

create policy "Users upload their photo files"
  on storage.objects
  for insert
  to authenticated
  with check (bucket_id = 'photos' and (storage.foldername(name))[1] = (select auth.uid())::text);

create policy "Users delete their photo files"
  on storage.objects
  for delete
  to authenticated
  using (bucket_id = 'photos' and (storage.foldername(name))[1] = (select auth.uid())::text);
