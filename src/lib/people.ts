import type { RequestSupabaseClient } from '@/lib/supabase/context';

type PersonName = { id: string; first_name: string; last_name: string | null };

const normalize = (value: string | null | undefined) => (value ?? '').trim().toLowerCase();

/** Names are encrypted in the database, so sorting happens after loading. */
export function comparePeople(
  a: { first_name: string; last_name: string | null },
  b: { first_name: string; last_name: string | null }
) {
  return (
    a.first_name.localeCompare(b.first_name) || (a.last_name ?? '').localeCompare(b.last_name ?? '')
  );
}

async function findPersonId(
  supabase: RequestSupabaseClient,
  userId: string,
  firstName: string,
  lastName: string | null
) {
  const { data, error } = await supabase
    .from('people')
    .select('id,first_name,last_name')
    .eq('user_id', userId)
    .returns<PersonName[]>();

  if (error) {
    throw error;
  }

  return data?.find(
    (person) =>
      normalize(person.first_name) === normalize(firstName) &&
      normalize(person.last_name) === normalize(lastName)
  )?.id;
}

export async function getOrCreatePersonId(
  supabase: RequestSupabaseClient,
  userId: string,
  firstName: string,
  lastName: string | null
): Promise<string> {
  const first = firstName.trim();
  const last = lastName?.trim() || null;

  const existingId = await findPersonId(supabase, userId, first, last);
  if (existingId) {
    return existingId;
  }

  // eslint-disable-next-line @typescript-eslint/no-explicit-any
  const peopleTable = supabase.from('people') as any;
  const { data: inserted, error: insertError } = await peopleTable
    .insert({ user_id: userId, first_name: first, last_name: last })
    .select('id')
    .maybeSingle();

  if ((insertError as { code?: string } | null)?.code === '23505') {
    // Race: another request created the same person first.
    const racedId = await findPersonId(supabase, userId, first, last);
    if (racedId) {
      return racedId;
    }
  }

  if (insertError || !inserted) {
    throw insertError ?? new Error('Failed to create person.');
  }

  return (inserted as { id: string }).id;
}
