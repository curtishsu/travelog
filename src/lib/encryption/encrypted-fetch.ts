import {
  COORDINATES_COLUMN,
  decryptValue,
  ENCRYPTED_TABLES,
  encryptRow,
  HASH_COLUMN
} from './row-encryption';
import type { TextCipher } from './text-cipher';

const REST_PATH = '/rest/v1/';

function assertNoEncryptedFilters(table: string, params: URLSearchParams) {
  const columns = ENCRYPTED_TABLES[table]?.text ?? [];
  for (const [key, value] of params) {
    const filtersEncrypted = columns.includes(key) && value !== 'is.null' && value !== 'not.is.null';
    const sortsEncrypted =
      key === 'order' && value.split(',').some((term) => columns.includes(term.split('.')[0]));
    if (filtersEncrypted || sortsEncrypted) {
      throw new Error(`${table} text is encrypted, so filter or sort it after loading, not in the query.`);
    }
  }
}

/**
 * A fetch for the Supabase client that encrypts rows on their way to the
 * database and decrypts them on the way back. Doing it here means no route can
 * forget to. Requests to auth and storage pass through untouched.
 */
export function createEncryptedFetch(getCipher: () => TextCipher): typeof fetch {
  return async (input, init) => {
    const rawUrl = typeof input === 'string' ? input : input instanceof URL ? input.href : input.url;
    const url = new URL(rawUrl);
    const pathStart = url.pathname.indexOf(REST_PATH);

    if (pathStart === -1) {
      return fetch(input, init);
    }

    const table = url.pathname.slice(pathStart + REST_PATH.length);
    const nextInit = { ...init };

    if (ENCRYPTED_TABLES[table]) {
      assertNoEncryptedFilters(table, url.searchParams);

      if (nextInit.body != null) {
        if (typeof nextInit.body !== 'string') {
          throw new Error(`Cannot encrypt a non-JSON request to ${table}.`);
        }
        const payload = JSON.parse(nextInit.body) as Record<string, unknown> | Record<string, unknown>[];
        const encrypted = Array.isArray(payload)
          ? payload.map((row) => encryptRow(table, row, getCipher()))
          : encryptRow(table, payload, getCipher());
        nextInit.body = JSON.stringify(encrypted);

        // Bulk inserts list their columns in the URL, and the database ignores any that are missing.
        const columns = url.searchParams.get('columns');
        if (columns) {
          const rows = Array.isArray(encrypted) ? encrypted : [encrypted];
          const added = [HASH_COLUMN, COORDINATES_COLUMN].filter((column) =>
            rows.some((row) => row[column] !== undefined)
          );
          url.searchParams.set('columns', [columns, ...added.map((column) => `"${column}"`)].join(','));
        }
      }
    }

    const response = await fetch(url.href, nextInit);

    if (!response.ok || !response.headers.get('content-type')?.includes('json')) {
      return response;
    }

    const text = await response.text();
    const headers = new Headers(response.headers);
    headers.delete('content-encoding');
    headers.delete('content-length');

    return new Response(text ? JSON.stringify(decryptValue(JSON.parse(text), getCipher())) : text, {
      status: response.status,
      statusText: response.statusText,
      headers
    });
  };
}
