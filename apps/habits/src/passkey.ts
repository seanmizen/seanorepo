import { fromBase64, randomBytes, toBase64 } from './crypto';

/**
 * Passkeys as a source of a secret (the WebAuthn extension "prf"). The secret
 * comes from the passkey and the salt, and stays in the browser. Sign-in does
 * not use the passkey, so the server checks nothing here (REQ-HABITS-023).
 */

export class NoPasskey extends Error {}

const CANCELLED = 'Passkey not used. Try again.';
const HAS_ONE = 'This device already has your passkey.';
const UNSUPPORTED = 'This passkey won’t work here. Use a recovery code.';

export const canUsePasskeys = () =>
  typeof PublicKeyCredential !== 'undefined' && !!navigator.credentials;

/** The passkey goes to the other devices of the user (the flag "BE"). */
const isSynced = (c: PublicKeyCredential) => {
  const { response } = c;
  if (!('getAuthenticatorData' in response)) return false;
  const data = (
    response as AuthenticatorAttestationResponse
  ).getAuthenticatorData();
  return (new Uint8Array(data)[32] & 0x08) !== 0;
};

type Prf = { enabled?: boolean; results?: { first?: BufferSource } };

const secretOf = (c: PublicKeyCredential) => {
  const { prf } = c.getClientExtensionResults() as { prf?: Prf };
  const first = prf?.results?.first;
  if (!first) return null;
  const bytes =
    first instanceof ArrayBuffer
      ? new Uint8Array(first)
      : new Uint8Array(first.buffer, first.byteOffset, first.byteLength);
  // A copy, and always 32 bytes.
  return bytes.length === 32 ? new Uint8Array(bytes) : null;
};

const ask = async (work: () => Promise<Credential | null>) => {
  let c: Credential | null;
  try {
    c = await work();
  } catch (e) {
    // From excludeCredentials: a passkey of this vault is here.
    const has = e instanceof DOMException && e.name === 'InvalidStateError';
    throw new NoPasskey(has ? HAS_ONE : CANCELLED);
  }
  if (!(c instanceof PublicKeyCredential)) throw new NoPasskey(CANCELLED);
  return c;
};

/**
 * Asks the browser to delete these passkeys (the WebAuthn Signal API). The
 * password manager decides, and never says what it did. False: this browser
 * cannot ask.
 */
export const forgetPasskeys = async (credentials: string[]) => {
  const api = (canUsePasskeys() ? PublicKeyCredential : {}) as {
    signalUnknownCredential?: (o: {
      rpId: string;
      credentialId: string;
    }) => Promise<void>;
  };
  if (typeof api.signalUnknownCredential !== 'function') return false;
  try {
    for (const credentialId of credentials)
      await api.signalUnknownCredential({
        rpId: window.location.hostname,
        credentialId,
      });
    return true;
  } catch {
    return false;
  }
};

/** The secret of one of these passkeys. The user picks which one. */
export const readPasskey = async (
  keys: { credential: string; salt: string }[],
) => {
  const c = await ask(() =>
    navigator.credentials.get({
      publicKey: {
        challenge: randomBytes(32),
        allowCredentials: keys.map((k) => ({
          type: 'public-key' as const,
          id: fromBase64(k.credential),
        })),
        // The secret is different with and without this check, so always ask.
        userVerification: 'required',
        extensions: {
          prf: {
            evalByCredential: Object.fromEntries(
              keys.map((k) => [k.credential, { first: fromBase64(k.salt) }]),
            ),
          },
        },
      },
    }),
  );
  const secret = secretOf(c);
  if (!secret) throw new NoPasskey(UNSUPPORTED);
  return { credential: toBase64(new Uint8Array(c.rawId)), secret };
};

/**
 * Makes a passkey, and gives its secret. Some browsers give the secret only
 * when the passkey is used. Safari lets the page ask for that only after a new
 * tap, so `nextTap` waits for one.
 */
export const makePasskey = async (
  username: string,
  existing: string[],
  nextTap: () => Promise<void>,
) => {
  const salt = randomBytes(32);
  const c = await ask(() =>
    navigator.credentials.create({
      publicKey: {
        challenge: randomBytes(32),
        rp: { name: 'Habits' },
        user: {
          id: randomBytes(16),
          name: `${username} (private habits)`,
          displayName: `${username} (private habits)`,
        },
        pubKeyCredParams: [
          { type: 'public-key', alg: -7 },
          { type: 'public-key', alg: -257 },
        ],
        excludeCredentials: existing.map((id) => ({
          type: 'public-key' as const,
          id: fromBase64(id),
        })),
        authenticatorSelection: {
          residentKey: 'preferred',
          userVerification: 'required',
        },
        extensions: { prf: { eval: { first: salt } } },
      },
    }),
  );
  const { prf } = c.getClientExtensionResults() as { prf?: Prf };
  if (!prf?.enabled && !prf?.results) throw new NoPasskey(UNSUPPORTED);
  const credential = toBase64(new Uint8Array(c.rawId));
  let secret = secretOf(c);
  if (!secret) {
    await nextTap();
    secret = (await readPasskey([{ credential, salt: toBase64(salt) }])).secret;
  }
  return { credential, salt: toBase64(salt), secret, synced: isSynced(c) };
};
