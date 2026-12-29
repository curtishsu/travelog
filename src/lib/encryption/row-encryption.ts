import { isEncrypted, type TextCipher } from './text-cipher';

type Row = Record<string, unknown>;

type TableRule = {
  /** Columns whose text is encrypted. */
  text: string[];
  /** Columns that together must be unique, ignoring case. Saved as text_hash. */
  unique?: string[];
  /** Whether lat/lng move into the encrypted coordinates column. */
  coordinates?: boolean;
};

export const HASH_COLUMN = 'text_hash';
export const COORDINATES_COLUMN = 'coordinates';

/** Single source of truth for what is encrypted. */
export const ENCRYPTED_TABLES: Record<string, TableRule> = {
  // A trip's timezone gives away where it was, so it counts as a place.
  trips: { text: ['name', 'reflection', 'timezone'], unique: ['name'] },
  trip_links: { text: ['label', 'url'] },
  trip_days: { text: ['highlight', 'journal_entry'] },
  trip_day_paragraphs: { text: ['text'] },
  trip_locations: { text: ['display_name', 'city', 'region', 'country'], coordinates: true },
  trip_day_hashtags: { text: ['hashtag'], unique: ['hashtag'] },
  trip_types: { text: ['type'], unique: ['type'] },
  trip_groups: { text: ['name'], unique: ['name'] },
  trip_group_members: { text: ['first_name', 'last_name'] },
  people: { text: ['first_name', 'last_name'], unique: ['first_name', 'last_name'] }
};

export function encryptRow(table: string, row: Row, cipher: TextCipher): Row {
  const rule = ENCRYPTED_TABLES[table];
  if (!rule) {
    return row;
  }

  const result: Row = { ...row };

  for (const column of rule.text) {
    const value = row[column];
    // Null and empty stay as they are: the database uses them to tell whether a day has content.
    if (typeof value === 'string' && value !== '') {
      result[column] = cipher.encrypt(value);
    }
  }

  if (rule.unique) {
    const present = rule.unique.filter((column) => row[column] !== undefined);
    if (present.length && present.length !== rule.unique.length) {
      throw new Error(`Saving ${table} needs all of: ${rule.unique.join(', ')}.`);
    }
    if (present.length) {
      result[HASH_COLUMN] = cipher.fingerprint(
        table,
        rule.unique.map((column) => row[column] as string | null)
      );
    }
  }

  if (rule.coordinates && (row.lat !== undefined || row.lng !== undefined)) {
    if (typeof row.lat !== 'number' || typeof row.lng !== 'number') {
      throw new Error(`Saving ${table} needs both lat and lng.`);
    }
    result[COORDINATES_COLUMN] = cipher.encrypt(JSON.stringify([row.lat, row.lng]));
    result.lat = null;
    result.lng = null;
  }

  return result;
}

/** Decrypts a PostgREST response, including nested relations and renamed ones. */
export function decryptValue(value: unknown, cipher: TextCipher): unknown {
  if (typeof value === 'string') {
    return isEncrypted(value) ? cipher.decrypt(value) : value;
  }
  if (Array.isArray(value)) {
    return value.map((item) => decryptValue(item, cipher));
  }
  if (!value || typeof value !== 'object') {
    return value;
  }

  const result: Row = {};
  for (const [key, item] of Object.entries(value)) {
    if (key !== HASH_COLUMN && key !== COORDINATES_COLUMN) {
      result[key] = decryptValue(item, cipher);
    }
  }

  const coordinates = (value as Row)[COORDINATES_COLUMN];
  if (isEncrypted(coordinates)) {
    const [lat, lng] = JSON.parse(cipher.decrypt(coordinates)) as [number, number];
    result.lat = lat;
    result.lng = lng;
  }

  return result;
}
