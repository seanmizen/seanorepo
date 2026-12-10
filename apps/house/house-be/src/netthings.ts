/**
 * The newest netthings tablet image, from the GitHub Releases of the repo
 * (REQ-HOUSE-025). `utils/netthings/release.sh` makes each release: the
 * tag `netthings-vX.Y.Z`, with the assets `kernel.itb` and `kernel.itb.sig`.
 * An urgent release has the asset `kernel.itb.urgent.sig` too: the tablet
 * installs it at any time of day (REQ-NETTHINGS-023).
 * The tablets read this manifest with no token, and check the signature
 * themselves (REQ-NETTHINGS-014), so this file trusts nothing that it
 * gives.
 *
 * GitHub's "latest release" is the release of another project, so the
 * list of releases is filtered here. A draft or a pre-release is not
 * given: `gh release edit <tag> --prerelease` stops an update.
 */

type NetthingsRelease = {
  version: string;
  tag: string;
  url: string;
  size: number;
  sha256: string;
  /** The ed25519 signature of the statement, base64. */
  sig: string;
  /** The ed25519 signature of the statement plus "urgent 1", base64. Only
   * for an urgent release. */
  urgentSig?: string;
  publishedAt: string | null;
};

type NetthingsReleases = {
  /** The newest release, or null when there is none. Throws when GitHub
   * does not answer and no earlier answer is in the cache. */
  latest: () => Promise<NetthingsRelease | null>;
};

/** GitHub allows 60 calls each hour with no token. */
const NETTHINGS_CACHE_MS = 10 * 60_000;
/** The size of the kernel-b partition on the tablet. */
const MAX_IMAGE = 32 * 1024 * 1024;
const TAG =
  /^netthings-(v(0|[1-9]\d{0,5})\.(0|[1-9]\d{0,5})\.(0|[1-9]\d{0,5}))$/;
const SIG = /^[A-Za-z0-9+/]{86}==$/;
const DIGEST = /^sha256:([0-9a-f]{64})$/;

// biome-ignore lint/suspicious/noExplicitAny: the GitHub JSON has no types here.
type Json = any;

/** Compares two "vX.Y.Z" versions: < 0, 0 or > 0. */
const compareVersions = (a: string, b: string): number => {
  const pa = a.slice(1).split('.').map(Number);
  const pb = b.slice(1).split('.').map(Number);
  for (let i = 0; i < 3; i++) {
    if (pa[i] !== pb[i]) return pa[i] - pb[i];
  }
  return 0;
};

/** The text form of the manifest, one "name value" line each. The tablet
 * reads it with sed (`utils/netthings/initramfs/nt-update`). */
const manifestText = (r: NetthingsRelease | null): string =>
  r
    ? [
        `version ${r.version}`,
        `url ${r.url}`,
        `size ${r.size}`,
        `sha256 ${r.sha256}`,
        `sig ${r.sig}`,
        ...(r.urgentSig ? [`urgent-sig ${r.urgentSig}`] : []),
        '',
      ].join('\n')
    : 'version none\n';

const createNetthingsReleases = ({
  repo,
  log,
  fetchFn = fetch,
  now = Date.now,
}: {
  repo: string;
  log: { warn: (m: string) => void };
  fetchFn?: typeof fetch;
  now?: () => number;
}): NetthingsReleases => {
  let cached: { at: number; value: NetthingsRelease | null } | null = null;
  let inflight: Promise<NetthingsRelease | null> | null = null;
  /** The signature of each asset URL. A release does not change its
   * assets. */
  const sigs = new Map<string, string>();
  const headers = {
    accept: 'application/vnd.github+json',
    'user-agent': 'house-be',
  };

  const sigOf = async (tag: string, asset: Json): Promise<string> => {
    const url = String(asset.browser_download_url);
    const known = sigs.get(url);
    if (known) return known;
    const r = await fetchFn(url, { headers: { 'user-agent': 'house-be' } });
    if (!r.ok) throw new Error(`${tag}: ${asset.name}: HTTP ${r.status}`);
    const sig = (await r.text()).trim();
    if (!SIG.test(sig))
      throw new Error(`${tag}: ${asset.name} is not base64 ed25519`);
    sigs.set(url, sig);
    return sig;
  };

  /** The urgent signature, or undefined. A bad one does not stop the
   * release: the tablet installs it in the night window. */
  const urgentSigOf = async (
    tag: string,
    asset: Json,
  ): Promise<string | undefined> => {
    if (!asset) return undefined;
    try {
      return await sigOf(tag, asset);
    } catch (e) {
      log.warn(`netthings: ${e}: the release is not urgent`);
      return undefined;
    }
  };

  /** The release `r` as a manifest, or null with a warning when it is not
   * complete (for example while release.sh still sends its assets). */
  const toRelease = async (
    r: Json,
    version: string,
  ): Promise<NetthingsRelease | null> => {
    const tag = r.tag_name as string;
    const assets: Json[] = Array.isArray(r.assets) ? r.assets : [];
    const itb = assets.find((a) => a?.name === 'kernel.itb');
    const sigAsset = assets.find((a) => a?.name === 'kernel.itb.sig');
    const urgentAsset = assets.find((a) => a?.name === 'kernel.itb.urgent.sig');
    const digest = DIGEST.exec(String(itb?.digest ?? ''));
    if (!itb || !sigAsset || !digest) {
      log.warn(
        `netthings: ${tag} has no kernel.itb, sha256 or kernel.itb.sig: skipped`,
      );
      return null;
    }
    const size = Number(itb.size);
    if (!Number.isInteger(size) || size <= 0 || size > MAX_IMAGE) {
      log.warn(
        `netthings: ${tag}: kernel.itb has a bad size (${itb.size}): skipped`,
      );
      return null;
    }
    try {
      const sig = await sigOf(tag, sigAsset);
      const urgentSig = await urgentSigOf(tag, urgentAsset);
      return {
        version,
        tag,
        url: String(itb.browser_download_url),
        size,
        sha256: digest[1],
        sig,
        ...(urgentSig ? { urgentSig } : {}),
        publishedAt: r.published_at ?? null,
      };
    } catch (e) {
      log.warn(`netthings: ${e}: skipped`);
      return null;
    }
  };

  const refresh = async (): Promise<NetthingsRelease | null> => {
    const r = await fetchFn(
      `https://api.github.com/repos/${repo}/releases?per_page=100`,
      { headers },
    );
    if (!r.ok) throw new Error(`GitHub releases: HTTP ${r.status}`);
    const list: Json = await r.json();
    if (!Array.isArray(list)) throw new Error('GitHub releases: not a list');
    const candidates = list
      .filter((x) => !x?.draft && !x?.prerelease)
      .map((x) => ({ x, m: TAG.exec(String(x?.tag_name ?? '')) }))
      .filter((c): c is { x: Json; m: RegExpExecArray } => c.m !== null)
      .sort((a, b) => compareVersions(b.m[1], a.m[1]));
    for (const { x, m } of candidates) {
      const release = await toRelease(x, m[1]);
      if (release) return release;
    }
    return null;
  };

  return {
    latest: async () => {
      const t = now();
      if (cached && t - cached.at < NETTHINGS_CACHE_MS) return cached.value;
      inflight ??= refresh()
        .then((value) => {
          cached = { at: now(), value };
          return value;
        })
        .catch((e) => {
          if (!cached) throw e;
          // Keep the last answer. Try again after the next cache time.
          log.warn(`netthings: ${e}: the last answer stays`);
          cached = { at: now(), value: cached.value };
          return cached.value;
        })
        .finally(() => {
          inflight = null;
        });
      return inflight;
    },
  };
};

export {
  compareVersions,
  createNetthingsReleases,
  manifestText,
  NETTHINGS_CACHE_MS,
};
export type { NetthingsRelease, NetthingsReleases };
