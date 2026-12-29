import { randomBytes } from 'node:crypto';

import { afterEach, describe, expect, it, vi } from 'vitest';

import { createEncryptedFetch } from './encrypted-fetch';
import { decryptValue, encryptRow } from './row-encryption';
import { createTextCipher, isEncrypted, parseMasterKey } from './text-cipher';

const masterKey = randomBytes(32);
const cipher = createTextCipher(masterKey, 'user-a');

afterEach(() => vi.unstubAllGlobals());

describe('text cipher', () => {
  it('round trips text and never repeats itself', () => {
    const text = 'Dinner in Lisboa 🇵🇹\n\nwith Sam';
    const first = cipher.encrypt(text);
    expect(first).not.toContain('Lisboa');
    expect(first).not.toBe(cipher.encrypt(text));
    expect(cipher.decrypt(first)).toBe(text);
  });

  it('leaves text saved before encryption readable', () => {
    expect(cipher.decrypt('Old trip')).toBe('Old trip');
  });

  it('refuses another user, another key or altered text', () => {
    const value = cipher.encrypt('secret');
    expect(() => createTextCipher(masterKey, 'user-b').decrypt(value)).toThrow();
    expect(() => createTextCipher(randomBytes(32), 'user-a').decrypt(value)).toThrow();
    expect(() => cipher.decrypt(value.slice(0, -4) + 'AAAA')).toThrow();
    expect(() => cipher.decrypt('enc:v1:short')).toThrow();
  });

  it('rejects malformed keys', () => {
    expect(parseMasterKey(masterKey.toString('base64'))).toEqual(masterKey);
    for (const bad of [undefined, '', 'password', randomBytes(16).toString('base64')]) {
      expect(() => parseMasterKey(bad)).toThrow(/openssl/);
    }
  });
});

describe('row encryption', () => {
  it('encrypts places and coordinates and restores them, including nested rows', () => {
    const location = { display_name: 'Lisbon', city: 'Lisbon', region: null, country: 'Portugal', lat: 38.7, lng: 0 };
    const saved = encryptRow('trip_locations', location, cipher);
    expect(JSON.stringify(saved)).not.toMatch(/Lisbon|Portugal|38\.7/);
    expect(saved).toMatchObject({ lat: null, lng: null, region: null });
    expect(decryptValue([{ day: { places: [saved] } }], cipher)).toEqual([{ day: { places: [location] } }]);
  });

  it('gives the same fingerprint to names that differ only by case', () => {
    const hash = (name: string) => encryptRow('trips', { name }, cipher).text_hash;
    expect(hash('Japan')).toBe(hash(' japan'));
    expect(hash('Japan')).not.toBe(hash('Peru'));
    expect(encryptRow('trips', { status: 'draft' }, cipher)).toEqual({ status: 'draft' });
  });

  it('refuses partial saves that would break uniqueness or lose a place', () => {
    expect(() => encryptRow('people', { first_name: 'Sam' }, cipher)).toThrow();
    expect(() => encryptRow('trip_locations', { lat: 1 }, cipher)).toThrow();
  });
});

describe('encrypted fetch', () => {
  const encryptedFetch = createEncryptedFetch(() => cipher);

  it('encrypts bulk inserts and lists the added columns', async () => {
    const network = vi.fn(async (_url: string, _init: RequestInit) => new Response(null, { status: 201 }));
    vi.stubGlobal('fetch', network);
    await encryptedFetch('https://db.test/rest/v1/trip_types?columns=%22type%22', {
      method: 'POST',
      body: JSON.stringify([{ type: 'beach' }])
    });
    const [url, init] = network.mock.calls[0];
    const [row] = JSON.parse(init.body as string);
    expect(new URL(url).searchParams.get('columns')).toBe('"type","text_hash"');
    expect(isEncrypted(row.type)).toBe(true);
  });

  it('refuses to filter or sort on encrypted text, but allows null checks', async () => {
    vi.stubGlobal('fetch', vi.fn(async () => new Response(null, { status: 204 })));
    await expect(encryptedFetch('https://db.test/rest/v1/people?first_name=ilike.sam')).rejects.toThrow();
    await expect(encryptedFetch('https://db.test/rest/v1/trips?order=start_date.desc,name.asc')).rejects.toThrow();
    await expect(encryptedFetch('https://db.test/rest/v1/trips?timezone=is.null')).resolves.toBeTruthy();
  });

  it('leaves auth and storage requests alone', async () => {
    const network = vi.fn(async () => new Response('{}'));
    vi.stubGlobal('fetch', network);
    const init = { method: 'POST', body: '{"name":"x"}' };
    await encryptedFetch('https://db.test/auth/v1/token', init);
    expect(network).toHaveBeenCalledWith('https://db.test/auth/v1/token', init);
  });
});
