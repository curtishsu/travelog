import { createCipheriv, createDecipheriv, createHmac, hkdfSync, randomBytes } from 'node:crypto';

// Text encryption for user-written content. Server only: the master key must
// never reach the browser or a mobile app.

export const ENCRYPTED_PREFIX = 'enc:v1:';

const KEY_BYTES = 32;
const IV_BYTES = 12;
const TAG_BYTES = 16;

export type TextCipher = {
  encrypt(plaintext: string): string;
  /** Returns text saved before encryption was introduced unchanged. */
  decrypt(value: string): string;
  /** Keyed fingerprint used only for case-insensitive uniqueness checks. */
  fingerprint(scope: string, parts: Array<string | null | undefined>): string;
};

export function isEncrypted(value: unknown): value is string {
  return typeof value === 'string' && value.startsWith(ENCRYPTED_PREFIX);
}

export function parseMasterKey(encoded: string | undefined): Buffer {
  const trimmed = encoded?.trim() ?? '';
  const key = Buffer.from(trimmed, 'base64');
  // The round trip rejects values that Node would silently truncate.
  if (key.length !== KEY_BYTES || key.toString('base64') !== trimmed) {
    throw new Error(
      'TEXT_ENCRYPTION_KEY must be 32 random bytes in base64. Generate one with: openssl rand -base64 32'
    );
  }
  return key;
}

/** Every user gets their own key, derived from the master key. */
export function createTextCipher(masterKey: Buffer, userId: string): TextCipher {
  if (!userId) {
    throw new Error('A user id is required to encrypt or decrypt text.');
  }

  const derived = Buffer.from(
    hkdfSync('sha256', masterKey, Buffer.alloc(0), `passport-text:v1:${userId}`, KEY_BYTES * 2)
  );
  const encryptionKey = derived.subarray(0, KEY_BYTES);
  const fingerprintKey = derived.subarray(KEY_BYTES);

  return {
    encrypt(plaintext) {
      const iv = randomBytes(IV_BYTES);
      const cipher = createCipheriv('aes-256-gcm', encryptionKey, iv);
      const body = Buffer.concat([cipher.update(plaintext, 'utf8'), cipher.final()]);
      return ENCRYPTED_PREFIX + Buffer.concat([iv, body, cipher.getAuthTag()]).toString('base64url');
    },

    decrypt(value) {
      if (!isEncrypted(value)) {
        return value;
      }
      try {
        const data = Buffer.from(value.slice(ENCRYPTED_PREFIX.length), 'base64url');
        const decipher = createDecipheriv('aes-256-gcm', encryptionKey, data.subarray(0, IV_BYTES), {
          authTagLength: TAG_BYTES
        });
        decipher.setAuthTag(data.subarray(data.length - TAG_BYTES));
        return Buffer.concat([
          decipher.update(data.subarray(IV_BYTES, data.length - TAG_BYTES)),
          decipher.final()
        ]).toString('utf8');
      } catch {
        throw new Error('Could not decrypt saved text. Check that TEXT_ENCRYPTION_KEY has not changed.');
      }
    },

    fingerprint(scope, parts) {
      const normalized = parts.map((part) => (part ?? '').trim().toLowerCase());
      return createHmac('sha256', fingerprintKey)
        .update(JSON.stringify([scope, ...normalized]))
        .digest('base64url');
    }
  };
}
