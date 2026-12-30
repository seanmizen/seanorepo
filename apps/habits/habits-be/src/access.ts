/**
 * Checks the Cloudflare Access JWT that Cloudflare adds to each request to
 * an Access application (the header Cf-Access-Jwt-Assertion). Each data
 * route needs a valid JWT (REQ-HABITS-002). A copy of the check in
 * apps/house/house-be/src/access.ts.
 *
 * The check: RS256 signature from a key in the team's certs, the `aud` of
 * this application, the issuer of the team, and `exp`/`nbf`.
 */

import type { webcrypto } from 'node:crypto';

type AccessIdentity = { email: string };

type AccessVerifier = {
  verify: (jwt: string) => Promise<AccessIdentity | null>;
};

type Jwk = webcrypto.JsonWebKey & { kid?: string };

type VerifierOptions = {
  /** For example "seanmizen.cloudflareaccess.com". */
  teamDomain: string;
  /** The AUD tag of the Access application. */
  aud: string;
  fetchFn?: (url: string) => Promise<Response>;
  now?: () => number;
};

/** The team's keys change rarely. Fetch them again after this time. */
const KEYS_TTL_MS = 60 * 60_000;
/** An unknown `kid` fetches the keys again, at most once in this time. */
const REFETCH_MIN_MS = 60_000;
/** Clock skew allowed for exp and nbf, in seconds. */
const LEEWAY_S = 60;

const b64url = (s: string) => Buffer.from(s, 'base64url');

const decodeJson = (part: string): Record<string, unknown> | null => {
  try {
    const v = JSON.parse(b64url(part).toString('utf8'));
    return v && typeof v === 'object' ? v : null;
  } catch {
    return null;
  }
};

const createAccessVerifier = ({
  teamDomain,
  aud,
  fetchFn = (url) => fetch(url),
  now = Date.now,
}: VerifierOptions): AccessVerifier => {
  const issuer = `https://${teamDomain}`;
  let keys = new Map<string, CryptoKey>();
  let fetchedAt = 0;

  const loadKeys = async () => {
    fetchedAt = now();
    const res = await fetchFn(`${issuer}/cdn-cgi/access/certs`);
    if (!res.ok) throw new Error(`Access certs: HTTP ${res.status}`);
    const body = (await res.json()) as { keys?: Jwk[] };
    const next = new Map<string, CryptoKey>();
    for (const jwk of body.keys ?? []) {
      if (!jwk.kid || jwk.kty !== 'RSA') continue;
      const key = await crypto.subtle.importKey(
        'jwk',
        jwk,
        { name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256' },
        false,
        ['verify'],
      );
      next.set(jwk.kid, key);
    }
    keys = next;
  };

  const keyFor = async (kid: string) => {
    const age = now() - fetchedAt;
    if (age > KEYS_TTL_MS || (!keys.has(kid) && age > REFETCH_MIN_MS)) {
      await loadKeys();
    }
    return keys.get(kid) ?? null;
  };

  const verify = async (jwt: string): Promise<AccessIdentity | null> => {
    const parts = jwt.split('.');
    if (parts.length !== 3) return null;
    const [h, p, sig] = parts;
    const header = decodeJson(h);
    const payload = decodeJson(p);
    if (!header || !payload) return null;
    if (header.alg !== 'RS256' || typeof header.kid !== 'string') return null;

    const key = await keyFor(header.kid);
    if (!key) return null;
    const ok = await crypto.subtle.verify(
      'RSASSA-PKCS1-v1_5',
      key,
      b64url(sig),
      new TextEncoder().encode(`${h}.${p}`),
    );
    if (!ok) return null;

    const audList = Array.isArray(payload.aud) ? payload.aud : [payload.aud];
    if (!audList.includes(aud)) return null;
    if (payload.iss !== issuer) return null;
    const t = now() / 1000;
    if (typeof payload.exp !== 'number' || payload.exp < t - LEEWAY_S) {
      return null;
    }
    if (typeof payload.nbf === 'number' && payload.nbf > t + LEEWAY_S) {
      return null;
    }
    const email = typeof payload.email === 'string' ? payload.email : '';
    return { email };
  };

  return { verify };
};

export { createAccessVerifier };
export type { AccessIdentity, AccessVerifier };
