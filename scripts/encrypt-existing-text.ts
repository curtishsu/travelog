/**
 * Encrypts text that was saved before encryption was introduced.
 *
 *   npm run encrypt:existing            checks everything and changes nothing
 *   npm run encrypt:existing -- --apply encrypts it
 *
 * Safe to stop and run again: rows that are already encrypted are skipped.
 * It never prints anyone's text.
 */
import { createClient } from '@supabase/supabase-js';

import {
  COORDINATES_COLUMN,
  decryptValue,
  ENCRYPTED_TABLES,
  encryptRow,
  HASH_COLUMN
} from '../src/lib/encryption/row-encryption';
import { createTextCipher, isEncrypted, parseMasterKey, type TextCipher } from '../src/lib/encryption/text-cipher';

type Row = Record<string, unknown> & { id: string };

const PAGE_SIZE = 500;
const apply = process.argv.includes('--apply');

function mustEnv(name: string) {
  const value = process.env[name];
  if (!value) {
    throw new Error(`Missing required environment variable: ${name}`);
  }
  return value;
}

const masterKey = parseMasterKey(mustEnv('TEXT_ENCRYPTION_KEY'));
const supabase = createClient(mustEnv('SUPABASE_URL'), mustEnv('SUPABASE_SERVICE_ROLE_KEY'), {
  auth: { autoRefreshToken: false, persistSession: false }
});

async function loadAll(table: string): Promise<Row[]> {
  const rows: Row[] = [];
  let lastId: string | null = null;
  for (;;) {
    let query = supabase.from(table).select('*').order('id').limit(PAGE_SIZE);
    if (lastId) {
      query = query.gt('id', lastId);
    }
    const { data, error } = await query;
    if (error) {
      throw new Error(`Could not read ${table}: ${error.message}`);
    }
    if (!data?.length) {
      return rows;
    }
    rows.push(...(data as Row[]));
    lastId = rows[rows.length - 1].id;
  }
}

function isDone(table: string, row: Row) {
  const rule = ENCRYPTED_TABLES[table];
  const textDone = rule.text.every((column) => !row[column] || isEncrypted(row[column]));
  return textDone && (!rule.coordinates || row.lat === null);
}

function hasEncrypted(table: string, row: Row) {
  return (
    ENCRYPTED_TABLES[table].text.some((column) => isEncrypted(row[column])) ||
    isEncrypted(row[COORDINATES_COLUMN])
  );
}

async function main() {
  const tables = Object.keys(ENCRYPTED_TABLES);
  const rows = new Map<string, Row[]>();
  for (const table of tables) {
    rows.set(table, await loadAll(table));
  }

  const ownerOf = (table: string) =>
    new Map((rows.get(table) ?? []).map((row) => [row.id, row.user_id as string]));
  const tripOwner = ownerOf('trips');
  const groupOwner = ownerOf('trip_groups');
  const dayOwner = new Map(
    (rows.get('trip_days') ?? []).map((row) => [row.id, tripOwner.get(row.trip_id as string)])
  );
  const findOwner = (row: Row) =>
    (row.user_id as string | undefined) ??
    tripOwner.get(row.trip_id as string) ??
    dayOwner.get(row.trip_day_id as string) ??
    groupOwner.get(row.trip_group_id as string);

  const ciphers = new Map<string, TextCipher>();
  const cipherFor = (table: string, row: Row) => {
    const owner = findOwner(row);
    if (!owner) {
      throw new Error(`Could not find who owns ${table} row ${row.id}. Run this again.`);
    }
    if (!ciphers.has(owner)) {
      ciphers.set(owner, createTextCipher(masterKey, owner));
    }
    return ciphers.get(owner)!;
  };

  // Reading back what is already encrypted proves this key is the one the live app uses.
  let alreadyEncrypted = 0;
  for (const table of tables) {
    for (const row of rows.get(table)!) {
      if (hasEncrypted(table, row)) {
        decryptValue(row, cipherFor(table, row));
        alreadyEncrypted += 1;
      }
    }
  }

  let pending = 0;
  for (const table of tables) {
    const count = rows.get(table)!.filter((row) => !isDone(table, row)).length;
    pending += count;
    console.log(`${table}: ${count} of ${rows.get(table)!.length} rows to encrypt`);
  }

  if (!apply) {
    console.log('\nNothing was changed. Add "-- --apply" to encrypt these rows.');
    return;
  }

  if (!pending) {
    console.log('\nEverything is already encrypted.');
    return;
  }

  if (!alreadyEncrypted) {
    throw new Error(
      'Nothing in the database is encrypted yet, so this key cannot be checked against the live app. ' +
        'Save a small edit to any trip in the live app, then run this again.'
    );
  }

  let changed = 0;
  let duplicates = 0;
  let skipped = 0;

  for (const table of tables) {
    for (const row of rows.get(table)!) {
      if (isDone(table, row)) {
        continue;
      }

      const cipher = cipherFor(table, row);
      const plain = decryptValue(row, cipher) as Row;
      const encrypted = encryptRow(table, plain, cipher);
      const updates: Record<string, unknown> = {};
      for (const [column, value] of Object.entries(encrypted)) {
        if (value !== plain[column]) {
          updates[column] = value;
        }
      }

      const save = (values: Record<string, unknown>) => {
        let query = supabase.from(table).update(values).eq('id', row.id);
        // If someone edited the row after it was loaded, leave their edit alone.
        if (typeof row.updated_at === 'string') {
          query = query.eq('updated_at', row.updated_at);
        }
        return query.select('id');
      };

      let { data, error } = await save(updates);
      if (error?.code === '23505') {
        // A row with the same name was added since. Keep both rather than lose either.
        duplicates += 1;
        const { [HASH_COLUMN]: _hash, ...withoutHash } = updates;
        void _hash;
        ({ data, error } = await save(withoutHash));
      }
      if (error) {
        throw new Error(`Could not encrypt ${table} row ${row.id}: ${error.message}`);
      }
      if (data?.length) {
        changed += 1;
      } else {
        skipped += 1;
      }
    }
  }

  console.log(`\nEncrypted ${changed} rows.`);
  if (duplicates) {
    console.log(`${duplicates} rows share a name with another row. Both were kept.`);
  }
  if (skipped) {
    console.log(`${skipped} rows changed while this ran and were left alone. Run it again to finish them.`);
  }
}

main().catch((error) => {
  console.error(error instanceof Error ? error.message : error);
  process.exitCode = 1;
});
