import type { RequestSupabaseClient } from '@/lib/supabase/context';
import { createSupabaseServiceClient } from '@/lib/supabase/service';

export const PHOTOS_BUCKET = 'photos';
export const SIGNED_PHOTO_URL_TTL_SECONDS = 60 * 60;

const SIGN_BATCH_SIZE = 500;

type PhotoUrls = { thumbnail_url: string; full_url: string };

/**
 * Photo rows store the object's Supabase URL. Returns its path inside the photos bucket, or null
 * when the URL points elsewhere (demo photos) or outside the given user's own folder.
 */
export function getOwnedPhotoPath(url: string, userId: string): string | null {
  try {
    const [, path] =
      new URL(url).pathname.match(/\/storage\/v1\/object\/(?:public|sign|authenticated)\/photos\/(.+)$/) ?? [];
    if (!path) {
      return null;
    }
    const decoded = decodeURIComponent(path);
    const segments = decoded.split('/');
    if (segments[0] !== userId || segments.some((part) => part === '' || part === '.' || part === '..')) {
      return null;
    }
    return decoded;
  } catch {
    return null;
  }
}

/** Replaces stored photo URLs with links that expire. Call after checking the user owns the rows. */
export async function signPhotos<T extends PhotoUrls>(
  supabase: RequestSupabaseClient,
  userId: string,
  photos: T[]
): Promise<T[]> {
  const paths = Array.from(
    new Set(
      photos
        .flatMap((photo) => [photo.thumbnail_url, photo.full_url])
        .map((url) => getOwnedPhotoPath(url, userId))
        .filter((path): path is string => path !== null)
    )
  );

  if (!paths.length) {
    return photos;
  }

  const batches: string[][] = [];
  for (let start = 0; start < paths.length; start += SIGN_BATCH_SIZE) {
    batches.push(paths.slice(start, start + SIGN_BATCH_SIZE));
  }

  const signedByPath = new Map<string, string>();
  await Promise.all(
    batches.map(async (batch) => {
      const { data, error } = await supabase.storage
        .from(PHOTOS_BUCKET)
        .createSignedUrls(batch, SIGNED_PHOTO_URL_TTL_SECONDS);
      if (error) {
        console.error('Failed to sign photo URLs', error);
        return;
      }
      for (const item of data) {
        if (item.path && item.signedUrl && !item.error) {
          signedByPath.set(item.path, item.signedUrl);
        }
      }
    })
  );

  // An unsigned URL stays as stored: it stops loading once the bucket is private, and exposes nothing.
  const sign = (url: string) => signedByPath.get(getOwnedPhotoPath(url, userId) ?? '') ?? url;
  return photos.map((photo) => ({
    ...photo,
    thumbnail_url: sign(photo.thumbnail_url),
    full_url: sign(photo.full_url)
  }));
}

/** Signs the photos of several trip days with one storage request. */
export async function signTripDayPhotos<P extends PhotoUrls, D extends { photos: P[] }>(
  supabase: RequestSupabaseClient,
  userId: string,
  days: D[]
): Promise<D[]> {
  const signed = await signPhotos(
    supabase,
    userId,
    days.flatMap((day) => day.photos ?? [])
  );
  let offset = 0;
  return days.map((day) => {
    const count = day.photos?.length ?? 0;
    const photos = signed.slice(offset, offset + count);
    offset += count;
    return { ...day, photos };
  });
}

export async function removeOwnedPhotoObjects(urls: string[], userId: string) {
  const paths = urls
    .map((url) => getOwnedPhotoPath(url, userId))
    .filter((path): path is string => path !== null);
  if (!paths.length) {
    return;
  }

  try {
    // The service client bypasses storage rules, so only paths in the user's own folder reach it.
    const { error } = await createSupabaseServiceClient().storage.from(PHOTOS_BUCKET).remove(paths);
    if (error) {
      throw error;
    }
  } catch (error) {
    // Log and continue – we don't want to block API response because of storage cleanup.
    console.error('Failed to remove photo objects', error);
  }
}
