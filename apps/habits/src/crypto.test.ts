import { describe, expect, test } from 'bun:test';
import {
  at,
  ENTRY_SIZE,
  fromBase64,
  HABIT_SIZE,
  importDataKey,
  newCode,
  newSealedSlug,
  parseCode,
  randomBytes,
  seal,
  toBase64,
  unseal,
  unwrapKey,
  wrapKey,
} from './crypto';

const key = () => importDataKey(randomBytes(32));
const hex = (s: string) => Uint8Array.from(Buffer.from(s, 'hex'));
const entry = { rest: false, values: { time: 45, groups: ['Push'] } };
const place = at.entry('p-1', '2026-12-30');

describe('the encryption of private habits (REQ-HABITS-023)', () => {
  test('a value comes back the same', async () => {
    const k = await key();
    expect(
      await unseal(k, await seal(k, entry, place, ENTRY_SIZE), place),
    ).toEqual(entry);
  });

  test('each changed bit fails', async () => {
    const k = await key();
    const good = fromBase64(await seal(k, entry, place, 16));
    for (let i = 0; i < good.length * 8; i++) {
      const bad = good.slice();
      bad[i >> 3] ^= 1 << (i & 7);
      expect(unseal(k, toBase64(bad), place)).rejects.toThrow();
    }
    for (const n of [0, 5, 28, good.length - 1])
      expect(unseal(k, toBase64(good.slice(0, n)), place)).rejects.toThrow();
  });

  test('a row at a different day, habit or user fails', async () => {
    const k = await key();
    const text = await seal(k, entry, place, ENTRY_SIZE);
    for (const other of [
      at.entry('p-1', '2026-12-29'),
      at.entry('p-2', '2026-12-30'),
      at.habit('p-1'),
    ])
      expect(unseal(k, text, other)).rejects.toThrow();
    expect(unseal(await key(), text, place)).rejects.toThrow();
  });

  test('equal values give different text, and lengths do not show', async () => {
    const k = await key();
    const make = (v: unknown, min: number) => seal(k, v, place, min);
    expect(await make(entry, ENTRY_SIZE)).not.toBe(
      await make(entry, ENTRY_SIZE),
    );
    const sizes = await Promise.all(
      [
        { rest: true, values: {} },
        { rest: false, values: {} },
        entry,
        {
          rest: false,
          values: { groups: ['Chest', 'Back', 'Legs', 'é👩‍👩‍👧'] },
        },
      ].map(async (v) => (await make(v, ENTRY_SIZE)).length),
    );
    expect(new Set(sizes).size).toBe(1);
    const names = await Promise.all(
      ['A', 'A'.repeat(40)].map(
        async (name) => (await make({ name }, HABIT_SIZE)).length,
      ),
    );
    expect(names[0]).toBe(names[1]);
    // A value over the limit has the next power of two.
    expect(fromBase64(await make('x'.repeat(300), 256)).length).toBe(
      512 + 1 + 12 + 16,
    );
  });

  test('the data key on the device cannot be read', async () => {
    const k = await key();
    expect(k.extractable).toBe(false);
    for (const format of ['raw', 'jwk'] as const)
      expect(crypto.subtle.exportKey(format as 'raw', k)).rejects.toThrow();
  });

  test('no nonce occurs twice in 1,000,000 encryptions', async () => {
    const k = await key();
    const seen = new Set<string>();
    for (let i = 0; i < 1000; i++) {
      const made = await Promise.all(
        Array.from({ length: 1000 }, () => seal(k, 1, 'x', 1)),
      );
      // The version and the nonce are the first 13 bytes.
      for (const s of made) seen.add(s.slice(0, 18));
    }
    expect(seen.size).toBe(1_000_000);
  }, 60_000);
});

describe('the keys (REQ-HABITS-024)', () => {
  const salt = randomBytes(32);
  const where = at.key('vault', 'key');

  test('the secret opens the data key, and nothing else does', async () => {
    const raw = randomBytes(32);
    const secret = parseCode(newCode()) as Uint8Array<ArrayBuffer>;
    const text = await wrapKey(raw, secret, salt, 'recovery', where);
    expect(await unwrapKey(text, secret, salt, 'recovery', where)).toEqual(raw);
    const other = parseCode(newCode()) as Uint8Array<ArrayBuffer>;
    expect(unwrapKey(text, other, salt, 'recovery', where)).rejects.toThrow();
    expect(
      unwrapKey(text, secret, randomBytes(32), 'recovery', where),
    ).rejects.toThrow();
    expect(unwrapKey(text, secret, salt, 'passkey', where)).rejects.toThrow();
    expect(
      unwrapKey(text, secret, salt, 'recovery', at.key('vault', 'b')),
    ).rejects.toThrow();
  });

  test('a recovery code has 160 bits, and a typed one works', () => {
    const codes = Array.from({ length: 2000 }, newCode);
    expect(new Set(codes).size).toBe(2000);
    for (const c of codes) {
      expect(c).toMatch(/^([0-9A-HJKMNP-TV-Z]{4}-){7}[0-9A-HJKMNP-TV-Z]{4}$/);
      expect(parseCode(c)?.length).toBe(20);
    }
    // Each character appears at each place, so no bits are fixed.
    for (let i = 0; i < 39; i++)
      if (i % 5 !== 4) expect(new Set(codes.map((c) => c[i])).size).toBe(32);
    const code = '01AB-CDEF-GHJK-MNPQ-RSTV-WXYZ-2345-6789';
    const typed = ' olab cdef ghjk mnpq rstv wxyz 2345 6789 ';
    expect(parseCode(typed)).toEqual(parseCode(code));
    for (const bad of ['', code.slice(1), `${code}0`, code.replace('A', 'U')])
      expect(parseCode(bad)).toBeNull();
    expect(newSealedSlug()).toMatch(/^p-[0-9a-f]{32}$/);
  });
});

describe('known answers', () => {
  test('AES-256-GCM: test case 16 of the GCM specification', async () => {
    const k = await importDataKey(
      hex('feffe9928665731c6d6a8f9467308308feffe9928665731c6d6a8f9467308308'),
    );
    const out = await crypto.subtle.encrypt(
      {
        name: 'AES-GCM',
        iv: hex('cafebabefacedbaddecaf888'),
        additionalData: hex('feedfacedeadbeeffeedfacedeadbeefabaddad2'),
      },
      k,
      hex(
        'd9313225f88406e5a55909c5aff5269a86a7a9531534f7da2e4c303d8a318a721c3c0c95956809532fcf0e2449a6b525b16aedf5aa0de657ba637b39',
      ),
    );
    expect(Buffer.from(out).toString('hex')).toBe(
      '522dc1f099567d07f47f37a32a84427d643a8cdcbfe5c0c97598a2bd2555d1aa8cb08e48590dbb3da7b08b1056828838c5f61e6393ba7a0abcc9f662' +
        '76fc6ece0f4e1768cddf8853bb2d551b',
    );
  });

  test('HKDF-SHA-256: test case 1 of RFC 5869', async () => {
    const k = await crypto.subtle.importKey(
      'raw',
      hex('0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b'),
      'HKDF',
      false,
      ['deriveBits'],
    );
    const out = await crypto.subtle.deriveBits(
      {
        name: 'HKDF',
        hash: 'SHA-256',
        salt: hex('000102030405060708090a0b0c'),
        info: hex('f0f1f2f3f4f5f6f7f8f9'),
      },
      k,
      336,
    );
    expect(Buffer.from(out).toString('hex')).toBe(
      '3cb25f25faacd57a90434f64d0362f2a2d2d0a90cf1a5a4c5db02d56ecc4c5bf34007208d5b887185865',
    );
  });

  test('a saved text from the first version still opens', async () => {
    const raw = Uint8Array.from({ length: 32 }, (_, i) => i);
    // Made with node:crypto, not with this module.
    const { createCipheriv } = await import('node:crypto');
    const nonce = Uint8Array.from({ length: 12 }, (_, i) => 200 + i);
    const c = createCipheriv('aes-256-gcm', raw, nonce);
    c.setAAD(Buffer.from('habits/v1/entry/p-1/2026-12-30'));
    const body = Buffer.concat([
      c.update('{"rest":true,"values":{}}   '),
      c.final(),
    ]);
    const text = Buffer.concat([
      Buffer.from([1]),
      nonce,
      body,
      c.getAuthTag(),
    ]).toString('base64url');
    expect(await unseal(await importDataKey(raw), text, place)).toEqual({
      rest: true,
      values: {},
    });
  });
});
