import { NextRequest } from 'next/server';

import { badRequest, ok, serverError, unauthorized } from '@/lib/http';
import { tripDayUpdateSchema } from '@/lib/schemas/trips';
import { signTripDayPhotos } from '@/lib/storage';
import { getSupabaseForRequest } from '@/lib/supabase/context';
import { inferTimeZoneFromCoordinates } from '@/lib/timezone.server';
import type { Database } from '@/types/database';

type TripDayRow = Database['public']['Tables']['trip_days']['Row'];
type TripRow = Database['public']['Tables']['trips']['Row'];
type TripLocationRow = Database['public']['Tables']['trip_locations']['Row'];
type PhotoRow = Database['public']['Tables']['photos']['Row'];
type TripDayParagraphRow = Database['public']['Tables']['trip_day_paragraphs']['Row'];
type TripLocationInsert = Database['public']['Tables']['trip_locations']['Insert'];
type TripDayHashtagInsert = Database['public']['Tables']['trip_day_hashtags']['Insert'];
type TripDayParagraphInsert = Database['public']['Tables']['trip_day_paragraphs']['Insert'];
type IncomingParagraph = { id?: string; text: string; isStory: boolean };

type Params = { params: { tripId: string; dayIndex: string } };

function sendDebugLog(
  runId: string,
  hypothesisId: string,
  location: string,
  message: string,
  data: Record<string, unknown>
) {
  fetch('http://127.0.0.1:7243/ingest/721ece90-4b6e-4038-9079-cbe4287c08ae', {
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      'X-Debug-Session-Id': '254b7b'
    },
    body: JSON.stringify({
      sessionId: '254b7b',
      runId,
      hypothesisId,
      location,
      message,
      data,
      timestamp: Date.now()
    })
  }).catch(() => {});
}

function splitJournalIntoParagraphs(journalEntry: string | null | undefined): string[] {
  if (!journalEntry?.trim()) {
    return [];
  }

  return journalEntry
    .replace(/\r\n/g, '\n')
    .split(/\n{2,}/)
    .map((value) => value.trim())
    .filter(Boolean);
}

function hasStoryCommandPrefix(text: string): boolean {
  return /^\s*(\/story|\[story\])\s+/i.test(text);
}

function stripStoryCommandPrefix(text: string): string {
  return text.replace(/^(\s*)(\/story|\[story\])\s+/i, '$1');
}

function buildJournalFromParagraphs(paragraphs: Array<{ text: string }>): string {
  return paragraphs.map((paragraph) => paragraph.text).join('\n\n');
}

export async function PATCH(request: NextRequest, { params }: Params) {
  const { tripId, dayIndex } = params;
  const index = Number.parseInt(dayIndex, 10);

  // #region agent log
  sendDebugLog('run1', 'H4', 'route.ts:PATCH:start', 'PATCH day update request received', {
    method: request.method,
    hasCookieHeader: Boolean(request.headers.get('cookie')),
    hasAuthorizationHeader: Boolean(request.headers.get('authorization')),
    dayIndexRaw: dayIndex,
    dayIndexParsed: index,
    tripIdPrefix: tripId.slice(0, 8)
  });
  // #endregion

  if (Number.isNaN(index) || index < 1) {
    return badRequest('Invalid day index.');
  }

  const { supabase, user, isDemoMode, authError } = await getSupabaseForRequest();

  // #region agent log
  sendDebugLog('run1', 'H1', 'route.ts:PATCH:auth', 'Auth state resolved for PATCH', {
    userPresent: Boolean(user?.id),
    isDemoMode,
    hasAuthError: Boolean(authError),
    authErrorMessage:
      authError && typeof authError === 'object' && 'message' in authError
        ? String((authError as { message?: string }).message ?? '')
        : null
  });
  // #endregion

  if (!user) {
    // #region agent log
    sendDebugLog('run1', 'H1', 'route.ts:PATCH:unauthorized-no-user', 'Returning unauthorized: no user', {
      reason: 'user-null'
    });
    // #endregion
    return unauthorized();
  }

  const userId = user.id;

  const payload = await request.json();
  const parseResult = tripDayUpdateSchema.safeParse(payload);

  if (!parseResult.success) {
    return badRequest('Invalid trip day payload', parseResult.error.flatten());
  }

  const { data: tripDay, error: dayError } = await supabase
    .from('trip_days')
    .select(
      `
        *,
        trip_locations(*),
        photos(*),
        trip_day_hashtags(*),
        trip_day_paragraphs(*)
      `
    )
    .eq('trip_id', tripId)
    .eq('day_index', index)
    .maybeSingle<TripDayRow & {
      trip_locations: TripLocationRow[];
      photos: PhotoRow[];
      trip_day_hashtags: Database['public']['Tables']['trip_day_hashtags']['Row'][];
      trip_day_paragraphs: TripDayParagraphRow[];
    }>();

  // #region agent log
  sendDebugLog('run1', 'H2', 'route.ts:PATCH:day-query', 'Trip day lookup result', {
    dayFound: Boolean(tripDay?.id),
    dayErrorCode:
      dayError && typeof dayError === 'object' && 'code' in dayError
        ? String((dayError as { code?: string }).code ?? '')
        : null,
    dayErrorMessage:
      dayError && typeof dayError === 'object' && 'message' in dayError
        ? String((dayError as { message?: string }).message ?? '')
        : null
  });
  // #endregion

  if (dayError || !tripDay) {
    return badRequest('Trip day not found.');
  }

  const { data: owningTrip, error: tripOwnershipError } = await supabase
    .from('trips')
    .select('*')
    .eq('id', tripId)
    .eq('user_id', userId)
    .maybeSingle<TripRow>();

  // #region agent log
  sendDebugLog('run1', 'H3', 'route.ts:PATCH:ownership-query', 'Trip ownership lookup result', {
    ownershipMatchFound: Boolean(owningTrip),
    hasTimezoneFieldInRow: Boolean(
      owningTrip && Object.prototype.hasOwnProperty.call(owningTrip, 'timezone')
    ),
    tripOwnershipErrorCode:
      tripOwnershipError && typeof tripOwnershipError === 'object' && 'code' in tripOwnershipError
        ? String((tripOwnershipError as { code?: string }).code ?? '')
        : null,
    tripOwnershipErrorMessage:
      tripOwnershipError && typeof tripOwnershipError === 'object' && 'message' in tripOwnershipError
        ? String((tripOwnershipError as { message?: string }).message ?? '')
        : null,
    userIdPrefix: userId.slice(0, 8),
    tripIdPrefix: tripId.slice(0, 8)
  });
  // #endregion

  if (tripOwnershipError || !owningTrip) {
    return unauthorized();
  }

  const tripTimezone =
    typeof (owningTrip as Record<string, unknown>).timezone === 'string'
      ? ((owningTrip as Record<string, unknown>).timezone as string)
      : null;
  const hasTimezoneColumn = Object.prototype.hasOwnProperty.call(owningTrip, 'timezone');

  const updates: Record<string, unknown> = {};

  if (parseResult.data.highlight !== undefined) {
    updates.highlight = parseResult.data.highlight;
  }

  const incomingParagraphs: IncomingParagraph[] | undefined =
    parseResult.data.paragraphs !== undefined
      ? parseResult.data.paragraphs.map((paragraph) => ({
          id: paragraph.id,
          text: stripStoryCommandPrefix(paragraph.text.replace(/\r\n/g, '\n')),
          isStory: (paragraph.isStory ?? false) || hasStoryCommandPrefix(paragraph.text)
        }))
      : parseResult.data.journalEntry !== undefined
      ? splitJournalIntoParagraphs(parseResult.data.journalEntry).map((text) => ({
          text: stripStoryCommandPrefix(text),
          isStory: hasStoryCommandPrefix(text)
        }))
      : undefined;

  if (incomingParagraphs !== undefined) {
    updates.journal_entry = buildJournalFromParagraphs(incomingParagraphs);
  } else if (parseResult.data.journalEntry !== undefined) {
    updates.journal_entry = parseResult.data.journalEntry;
  }

  if (parseResult.data.isLocked !== undefined) {
    updates.is_locked = parseResult.data.isLocked;
  }

  if (parseResult.data.isFavorite !== undefined) {
    updates.is_favorite = parseResult.data.isFavorite;
  }

  try {
    // eslint-disable-next-line @typescript-eslint/no-explicit-any
    const tripDaysTable = supabase.from('trip_days') as any;
    if (Object.keys(updates).length) {
      const { error: updateError } = await tripDaysTable
        .update(updates)
        .eq('id', tripDay.id);
      if (updateError) {
        throw updateError;
      }
    }

    if (incomingParagraphs !== undefined) {
      // eslint-disable-next-line @typescript-eslint/no-explicit-any
      const tripDayParagraphsTable = supabase.from('trip_day_paragraphs') as any;
      const { error: deleteParagraphsError } = await tripDayParagraphsTable
        .delete()
        .eq('trip_day_id', tripDay.id);
      if (deleteParagraphsError) {
        throw deleteParagraphsError;
      }

      if (incomingParagraphs.length) {
        const paragraphRows: TripDayParagraphInsert[] = incomingParagraphs.map((paragraph, index) => ({
          id: paragraph.id ?? crypto.randomUUID(),
          trip_day_id: tripDay.id,
          position: index + 1,
          text: paragraph.text,
          is_story: paragraph.isStory
        }));
        const { error: insertParagraphsError } = await tripDayParagraphsTable.insert(paragraphRows);
        if (insertParagraphsError) {
          throw insertParagraphsError;
        }
      }
    }

    if (parseResult.data.hashtags) {
      const normalized = Array.from(new Set(parseResult.data.hashtags));
      // eslint-disable-next-line @typescript-eslint/no-explicit-any
      const tripDayHashtagsTable = supabase.from('trip_day_hashtags') as any;
      const { error: deleteError } = await tripDayHashtagsTable
        .delete()
        .eq('trip_day_id', tripDay.id);
      if (deleteError) {
        throw deleteError;
      }
      if (normalized.length) {
        const hashtagRows: TripDayHashtagInsert[] = normalized.map((tag) => ({
          trip_day_id: tripDay.id,
          hashtag: tag
        }));
        const { error: insertHashtagError } = await tripDayHashtagsTable.insert(hashtagRows);
        if (insertHashtagError) {
          throw insertHashtagError;
        }
      }
    }

    if (parseResult.data.locationsToAdd?.length) {
      const locationRows: TripLocationInsert[] = parseResult.data.locationsToAdd.map((location) => ({
        trip_day_id: tripDay.id,
        display_name: location.displayName,
        city: location.city ?? null,
        region: location.region ?? null,
        country: location.country ?? null,
        lat: location.lat,
        lng: location.lng
      }));
      // eslint-disable-next-line @typescript-eslint/no-explicit-any
      const tripLocationsTable = supabase.from('trip_locations') as any;
      const { error: insertLocationsError } = await tripLocationsTable.insert(locationRows);
      if (insertLocationsError) {
        throw insertLocationsError;
      }

      if (hasTimezoneColumn && !tripTimezone) {
        const firstAddedLocation = parseResult.data.locationsToAdd[0];
        const inferredTimeZone = inferTimeZoneFromCoordinates(
          firstAddedLocation.lat,
          firstAddedLocation.lng
        );
        if (inferredTimeZone) {
          // eslint-disable-next-line @typescript-eslint/no-explicit-any
          const tripsTable = supabase.from('trips') as any;
          const { error: updateTripTimeZoneError } = await tripsTable
            .update({ timezone: inferredTimeZone })
            .eq('id', tripId)
            .is('timezone', null);
          if (updateTripTimeZoneError) {
            throw updateTripTimeZoneError;
          }
        }
      }
    }

    if (parseResult.data.locationIdsToRemove?.length) {
      // eslint-disable-next-line @typescript-eslint/no-explicit-any
      const tripLocationsTable = supabase.from('trip_locations') as any;
      const { error: deleteLocationsError } = await tripLocationsTable
        .delete()
        .in('id', parseResult.data.locationIdsToRemove);
      if (deleteLocationsError) {
        throw deleteLocationsError;
      }
    }

    const { data: refreshedDay, error: refreshError } = await tripDaysTable
      .select(
        `
          *,
          trip_locations(*),
          photos(*),
          trip_day_hashtags(*),
          trip_day_paragraphs(*)
        `
      )
      .eq('id', tripDay.id)
      .single();

    const typedRefreshedDay = refreshedDay as
      | (TripDayRow & {
          trip_locations: TripLocationRow[];
          photos: PhotoRow[];
          trip_day_hashtags: Database['public']['Tables']['trip_day_hashtags']['Row'][];
          trip_day_paragraphs: TripDayParagraphRow[];
        })
      | null;

    if (refreshError || !typedRefreshedDay) {
      throw refreshError ?? new Error('Failed to reload trip day.');
    }

    const [signedDay] = await signTripDayPhotos(supabase, userId, [typedRefreshedDay]);

    return ok({ tripDay: signedDay });
  } catch (error) {
    console.error('[PATCH /api/trips/:id/days/:dayIndex] failed', error);
    return serverError('Failed to update trip day.');
  }
}

