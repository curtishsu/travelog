import { afterEach, describe, expect, it, vi } from 'vitest';

import { updateTrip, type TripUpdatePayload } from './api';

async function sentBody(payload: TripUpdatePayload) {
  const fetchMock = vi.fn().mockResolvedValue(Response.json({ trip: {}, overlapWarning: null }));
  vi.stubGlobal('fetch', fetchMock);
  await updateTrip('trip-1', payload);
  return JSON.parse(fetchMock.mock.calls[0][1].body as string);
}

describe('updateTrip', () => {
  afterEach(() => {
    vi.unstubAllGlobals();
  });

  it.each<TripUpdatePayload>([
    { isTripContentLocked: true },
    { isReflectionLocked: true },
    { reflection: 'A good trip' }
  ])('leaves trip groups alone when saving %o', async (payload) => {
    expect(await sentBody(payload)).toEqual(payload);
  });

  it('still clears trip groups when asked to', async () => {
    expect(await sentBody({ tripGroupId: null, companionGroupIds: [] })).toEqual({
      tripGroupId: null,
      companionGroupIds: []
    });
  });
});
