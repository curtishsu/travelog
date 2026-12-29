import { describe, expect, it, vi } from 'vitest';

import type { RequestSupabaseClient } from '@/lib/supabase/context';
import { getOwnedPhotoPath, signTripDayPhotos } from '@/lib/storage';

vi.mock('@/lib/supabase/service', () => ({ createSupabaseServiceClient: vi.fn() }));

const base = 'https://project.supabase.co/storage/v1/object';
const stored = (path: string) => `${base}/public/photos/${path}`;

function clientReturning(createSignedUrls: (paths: string[]) => unknown) {
  return {
    storage: { from: () => ({ createSignedUrls: async (paths: string[]) => createSignedUrls(paths) }) }
  } as unknown as RequestSupabaseClient;
}

describe('getOwnedPhotoPath', () => {
  it('reads the path from public and signed URLs', () => {
    expect(getOwnedPhotoPath(stored('user-a/t/d/full/1.jpg'), 'user-a')).toBe('user-a/t/d/full/1.jpg');
    expect(getOwnedPhotoPath(`${base}/sign/photos/user-a/1.jpg?token=x`, 'user-a')).toBe('user-a/1.jpg');
  });

  it("rejects other users' folders, path traversal, other buckets and other sites", () => {
    expect(getOwnedPhotoPath(stored('user-b/1.jpg'), 'user-a')).toBeNull();
    expect(getOwnedPhotoPath(stored('user-a/..%2Fuser-b/1.jpg'), 'user-a')).toBeNull();
    expect(getOwnedPhotoPath(`${base}/public/other/user-a/1.jpg`, 'user-a')).toBeNull();
    expect(getOwnedPhotoPath('https://picsum.photos/seed/1/420/280', 'user-a')).toBeNull();
    expect(getOwnedPhotoPath('not a url', 'user-a')).toBeNull();
  });
});

describe('signTripDayPhotos', () => {
  const days = [
    { id: 'd1', photos: [{ thumbnail_url: stored('user-a/t1.jpg'), full_url: stored('user-a/f1.jpg') }] },
    { id: 'd2', photos: [] },
    {
      id: 'd3',
      photos: [{ thumbnail_url: 'https://picsum.photos/1', full_url: stored('user-b/secret.jpg') }]
    }
  ];

  it('signs only owned photos and keeps them on their day', async () => {
    const requested: string[][] = [];
    const client = clientReturning((paths) => {
      requested.push(paths);
      return { data: paths.map((path) => ({ path, signedUrl: `signed:${path}`, error: null })), error: null };
    });

    const result = await signTripDayPhotos(client, 'user-a', days);

    expect(requested).toEqual([['user-a/t1.jpg', 'user-a/f1.jpg']]);
    expect(result[0].photos).toEqual([
      { thumbnail_url: 'signed:user-a/t1.jpg', full_url: 'signed:user-a/f1.jpg' }
    ]);
    expect(result[1].photos).toEqual([]);
    expect(result[2].photos).toEqual(days[2].photos);
  });

  it('keeps the stored URL when signing fails', async () => {
    vi.spyOn(console, 'error').mockImplementation(() => undefined);
    const client = clientReturning(() => ({ data: null, error: new Error('denied') }));
    expect(await signTripDayPhotos(client, 'user-a', days)).toEqual(days);
  });
});
