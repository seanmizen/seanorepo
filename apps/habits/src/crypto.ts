/**
 * The encryption of private habits (REQ-HABITS-023). All of it runs in the
 * browser, with WebCrypto. The server gets only what seal() and wrapKey()
 * give.
 *
 * - Data key: 256 random bits for each user. It encrypts each habit and each
 *   entry with AES-256-GCM.
 * - Wrapping key: from a passkey (its PRF secret) or from the recovery code,
 *   through HKDF-SHA-256. It encrypts the data key.
 *
 * Each ciphertext is bound to its place (`where`): the slug, and the date of
 * an entry. A row that somebody moves to a different place does not decrypt.
 *
 * Format: base64url of version (1 byte), nonce (12), ciphertext and tag (16).
 */

const VERSION = 1;
const NONCE = 12;
const HEAD = 1 + NONCE;
const TAG = 16;
/** The recovery code has 160 random bits, so it needs no slow hash. */
const CODE_BYTES = 20;
/** Crockford base32: no I, L, O or U. */
const ALPHABET = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';

type Bytes = Uint8Array<ArrayBuffer>;

const utf8 = (s: string) => new TextEncoder().encode(s) as Bytes;

export const randomBytes = (n: number): Bytes =>
  crypto.getRandomValues(new Uint8Array(n));

export const toBase64 = (b: Uint8Array): string => {
  let s = '';
  for (const x of b) s += String.fromCharCode(x);
  return btoa(s).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
};

export const fromBase64 = (s: string): Bytes =>
  Uint8Array.from(atob(s.replace(/-/g, '+').replace(/_/g, '/')), (c) =>
    c.charCodeAt(0),
  );

const hex = (b: Uint8Array) =>
  [...b].map((x) => x.toString(16).padStart(2, '0')).join('');

/** A slug that says nothing about the habit. */
export const newSealedSlug = () => `p-${hex(randomBytes(16))}`;

/** The places that a ciphertext can be bound to. */
export const at = {
  habit: (slug: string) => `habits/v1/habit/${slug}`,
  entry: (slug: string, date: string) => `habits/v1/entry/${slug}/${date}`,
  order: (vault: string) => `habits/v1/order/${vault}`,
  key: (vault: string, keyId: string) => `habits/v1/key/${vault}/${keyId}`,
};

const encrypt = async (key: CryptoKey, plain: Bytes, where: string) => {
  const nonce = randomBytes(NONCE);
  const body = await crypto.subtle.encrypt(
    { name: 'AES-GCM', iv: nonce, additionalData: utf8(where) },
    key,
    plain,
  );
  const out = new Uint8Array(HEAD + body.byteLength);
  out[0] = VERSION;
  out.set(nonce, 1);
  out.set(new Uint8Array(body), HEAD);
  return toBase64(out);
};

const decrypt = async (key: CryptoKey, text: string, where: string) => {
  const all = fromBase64(text);
  if (all[0] !== VERSION || all.length < HEAD + TAG)
    throw new Error('This ciphertext has an unknown format.');
  return new Uint8Array(
    await crypto.subtle.decrypt(
      {
        name: 'AES-GCM',
        iv: all.subarray(1, HEAD),
        additionalData: utf8(where),
      },
      key,
      all.subarray(HEAD),
    ),
  );
};

/**
 * Encrypts `value` as JSON. Spaces after the JSON make its size `min`, or the
 * next power of two, so the size does not show what is in it.
 */
export const seal = (
  key: CryptoKey,
  value: unknown,
  where: string,
  min: number,
) => {
  const json = utf8(JSON.stringify(value));
  let size = min;
  while (size < json.length) size *= 2;
  const padded = new Uint8Array(size).fill(0x20);
  padded.set(json);
  return encrypt(key, padded, where);
};

/** Throws when the key, the place or one bit of the text is wrong. */
export const unseal = async (
  key: CryptoKey,
  text: string,
  where: string,
): Promise<unknown> =>
  JSON.parse(new TextDecoder().decode(await decrypt(key, text, where)));

/** An entry has 256 bytes or more, and a habit 2048 or more. */
export const ENTRY_SIZE = 256;
export const HABIT_SIZE = 2048;
export const ORDER_SIZE = 4096;

/** The data key for use. No script can read its bytes from it. */
export const importDataKey = (raw: Bytes) =>
  crypto.subtle.importKey('raw', raw, 'AES-GCM', false, ['encrypt', 'decrypt']);

/** The wrapping key from the secret of a passkey, or from a recovery code. */
const wrappingKey = async (secret: Bytes, salt: Bytes, kind: string) =>
  crypto.subtle.deriveKey(
    {
      name: 'HKDF',
      hash: 'SHA-256',
      salt,
      info: utf8(`habits/v1/wrap/${kind}`),
    },
    await crypto.subtle.importKey('raw', secret, 'HKDF', false, ['deriveKey']),
    { name: 'AES-GCM', length: 256 },
    false,
    ['encrypt', 'decrypt'],
  );

export const wrapKey = async (
  raw: Bytes,
  secret: Bytes,
  salt: Bytes,
  kind: string,
  where: string,
) => encrypt(await wrappingKey(secret, salt, kind), raw, where);

/** The data key. Throws when the secret is wrong. */
export const unwrapKey = async (
  wrapped: string,
  secret: Bytes,
  salt: Bytes,
  kind: string,
  where: string,
) => decrypt(await wrappingKey(secret, salt, kind), wrapped, where);

/** A new recovery code: 8 groups of 4 characters. */
export const newCode = () => {
  let bits = 0n;
  for (const b of randomBytes(CODE_BYTES)) bits = (bits << 8n) | BigInt(b);
  let out = '';
  for (let i = 0; i < 32; i++) {
    out = ALPHABET[Number(bits & 31n)] + out;
    bits >>= 5n;
  }
  return (out.match(/.{4}/g) as string[]).join('-');
};

/** The bytes of a typed code, or null. Spaces, case, O and I do not matter. */
export const parseCode = (text: string): Bytes | null => {
  const s = text
    .toUpperCase()
    .replace(/[\s-]/g, '')
    .replace(/O/g, '0')
    .replace(/[IL]/g, '1');
  if (s.length !== 32 || [...s].some((c) => !ALPHABET.includes(c))) return null;
  let bits = 0n;
  for (const c of s) bits = (bits << 5n) | BigInt(ALPHABET.indexOf(c));
  const out = new Uint8Array(CODE_BYTES);
  for (let i = CODE_BYTES - 1; i >= 0; i--) {
    out[i] = Number(bits & 255n);
    bits >>= 8n;
  }
  return out;
};
