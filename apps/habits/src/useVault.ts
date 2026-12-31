import {
  createContext,
  useCallback,
  useContext,
  useEffect,
  useRef,
  useState,
} from 'react';
import {
  ApiError,
  addVaultKey,
  createVault,
  discardVault,
  getVault,
  type Vault,
  type VaultKey,
} from './api';
import {
  at,
  fromBase64,
  importDataKey,
  newCode,
  parseCode,
  randomBytes,
  toBase64,
  unwrapKey,
  wrapKey,
} from './crypto';
import { keepOnly, savedKey, saveKey } from './keyStore';
import {
  canUsePasskeys,
  forgetPasskeys,
  makePasskey,
  readPasskey,
} from './passkey';

/**
 * The vault of the user: the keys for the private habits (REQ-HABITS-023,
 * REQ-HABITS-024). none: not set up. locked: this device has no key.
 */
export type OpenVault = { status: 'open'; vault: Vault; key: CryptoKey };
export type VaultState =
  | { status: 'none' }
  | { status: 'locked'; vault: Vault }
  | OpenVault;

type RawKey = Uint8Array<ArrayBuffer>;

const newId = () =>
  [...randomBytes(16)].map((b) => b.toString(16).padStart(2, '0')).join('');

const makeKey = async (
  raw: RawKey,
  vaultId: string,
  kind: VaultKey['kind'],
  secret: RawKey,
  salt: string,
  credential: string | null,
): Promise<VaultKey> => {
  const id = newId();
  const wrapped = await wrapKey(
    raw,
    secret,
    fromBase64(salt),
    kind,
    at.key(vaultId, id),
  );
  return { id, kind, credential, salt, wrapped };
};

const recoveryKey = async (raw: RawKey, vaultId: string) => {
  const code = newCode();
  const key = await makeKey(
    raw,
    vaultId,
    'recovery',
    parseCode(code) as RawKey,
    toBase64(randomBytes(32)),
    null,
  );
  return { code, key };
};

const passkeyKey = async (
  raw: RawKey,
  vaultId: string,
  username: string,
  existing: string[],
  nextTap: () => Promise<void>,
) => {
  const p = await makePasskey(username, existing, nextTap);
  return {
    synced: p.synced,
    key: await makeKey(raw, vaultId, 'passkey', p.secret, p.salt, p.credential),
  };
};

const passkeysOf = (v: Vault) =>
  v.keys.filter(
    (k) => k.kind === 'passkey' && k.credential !== null,
  ) as (VaultKey & { credential: string })[];

/** A recovery code that nobody saved yet. The page has it, and not the server. */
type Backup = { vaultId: string; code: string; key: VaultKey; synced: boolean };

const withPasskey = async (vault: Vault): Promise<RawKey> => {
  const keys = passkeysOf(vault);
  const { credential, secret } = await readPasskey(keys);
  const k = keys.find((x) => x.credential === credential);
  if (!k) throw new Error('This passkey is not for your private habits.');
  return unwrapKey(
    k.wrapped,
    secret,
    fromBase64(k.salt),
    k.kind,
    at.key(vault.id, k.id),
  );
};

const withCode = async (vault: Vault, text: string): Promise<RawKey> => {
  const secret = parseCode(text);
  if (!secret)
    throw new Error('A recovery code is 8 groups of 4 letters and numbers.');
  for (const k of vault.keys.filter((x) => x.kind === 'recovery')) {
    try {
      return await unwrapKey(
        k.wrapped,
        secret,
        fromBase64(k.salt),
        k.kind,
        at.key(vault.id, k.id),
      );
    } catch {
      // Not this key.
    }
  }
  throw new Error('That’s not your recovery code.');
};

export const hasPasskey = (v: Vault) => passkeysOf(v).length > 0;

export const hasRecovery = (v: Vault) =>
  v.keys.some((k) => k.kind === 'recovery');

/** The state of the vault, and each way to open it. */
export const useLoadVault = (username: string) => {
  const [state, setState] = useState<VaultState | null>(null);
  const [failed, setFailed] = useState(false);
  const [backup, setBackup] = useState<Backup | null>(null);
  /** The code that opened this vault here. Only the page has it. */
  const [used, setUsed] = useState<{ vaultId: string; code: string } | null>(
    null,
  );

  const now = useRef<VaultState | null>(null);
  /** A slow old answer must not replace a newer state. */
  const turn = useRef(0);
  /** This device could save the key. Some private modes cannot. */
  const kept = useRef(false);
  const show = useCallback((next: VaultState) => {
    now.current = next;
    setState(next);
  }, []);

  const refresh = useCallback(async () => {
    const mine = ++turn.current;
    try {
      const vault = await getVault();
      if (turn.current !== mine) return;
      await keepOnly(vault?.id ?? null);
      const saved = vault && (await savedKey(vault.id));
      if (turn.current !== mine) return;
      setFailed(false);
      if (!vault) return show({ status: 'none' });
      const old = now.current;
      const same =
        old?.status === 'open' && old.vault.id === vault.id ? old.key : null;
      if (saved) kept.current = true;
      // A key that was saved and is gone: another tab signed out. The same
      // key object stays, so the days do not load again.
      const key = saved || !kept.current ? (same ?? saved) : null;
      show(key ? { status: 'open', vault, key } : { status: 'locked', vault });
    } catch {
      if (turn.current === mine) setFailed(true);
    }
  }, [show]);
  useEffect(() => {
    refresh();
  }, [refresh]);

  const open = useCallback(
    async (vault: Vault, raw: RawKey): Promise<OpenVault> => {
      const key = await importDataKey(raw);
      raw.fill(0);
      turn.current++;
      kept.current = await saveKey(vault.id, key);
      turn.current++;
      const next: OpenVault = { status: 'open', vault, key };
      show(next);
      return next;
    },
    [show],
  );

  const vault = state && state.status !== 'none' ? state.vault : null;
  const create = (v: Vault, raw: RawKey) =>
    createVault(v).then(
      () => open(v, raw),
      async (e) => {
        // Another device was first. These keys open nothing, so drop them.
        if (e instanceof ApiError && e.status === 409) await refresh();
        throw e;
      },
    );
  const need = () => {
    if (!vault) throw new Error('Set up private habits first.');
    return vault;
  };
  return {
    state,
    failed,
    username,
    refresh,
    /** The new code of a vault that has only a passkey, just after the setup. */
    backup: backup?.vaultId === vault?.id ? backup : null,
    dropBackup: () => setBackup(null),
    /** A passkey is enough. The recovery code is a backup for later. */
    setUpWithPasskey: async (nextTap: () => Promise<void>) => {
      const id = newId();
      const raw = randomBytes(32);
      const p = await passkeyKey(raw, id, username, [], nextTap);
      // Now, while the data key is here. Later it needs the passkey again.
      const { code, key } = await recoveryKey(raw, id);
      const next = await create({ id, keys: [p.key] }, raw);
      setBackup({ vaultId: id, code, key, synced: p.synced });
      return next;
    },
    /** No passkey, so nothing goes to the server before the user has the code. */
    setUpWithCode: async () => {
      const id = newId();
      const raw = randomBytes(32);
      const { code, key } = await recoveryKey(raw, id);
      return { code, finish: () => create({ id, keys: [key] }, raw) };
    },
    unlockWithPasskey: async () => open(need(), await withPasskey(need())),
    unlockWithCode: async (code: string) => {
      const v = need();
      const next = await open(v, await withCode(v, code));
      if (canUsePasskeys()) setUsed({ vaultId: v.id, code });
      return next;
    },
    /**
     * The user has a passkey, and typed the code here: it is on another device.
     * A user with only a code did not want a passkey, so do not ask again.
     */
    offerPasskey:
      used !== null &&
      used.vaultId === vault?.id &&
      vault !== null &&
      hasPasskey(vault),
    dropPasskeyOffer: () => setUsed(null),
    /** Needs the code: the key on this device cannot be read again. */
    addPasskey: async (nextTap: () => Promise<void>, code?: string) => {
      const v = need();
      const raw = await withCode(v, code ?? used?.code ?? '');
      const existing = passkeysOf(v).map((k) => k.credential);
      const { key } = await passkeyKey(raw, v.id, username, existing, nextTap);
      await addVaultKey(v.id, key);
      setUsed(null);
      await refresh();
    },
    /**
     * Discards each passkey and the recovery code (REQ-HABITS-028). Each habit
     * must be open first. True: the browser was asked to delete the passkeys.
     */
    discard: async () => {
      const v = need();
      await discardVault(v.id);
      const asked = await forgetPasskeys(
        passkeysOf(v).map((k) => k.credential),
      );
      await refresh();
      return asked;
    },
    /** The old code works until finish(). */
    prepareCode: async () => {
      const v = need();
      const { code, key } =
        backup?.vaultId === v.id
          ? backup
          : await recoveryKey(await withPasskey(v), v.id);
      return {
        code,
        finish: async () => {
          await addVaultKey(v.id, key);
          setBackup(null);
          await refresh();
        },
      };
    },
  };
};

export type VaultActions = Omit<ReturnType<typeof useLoadVault>, 'state'> & {
  state: VaultState;
};

export const VaultContext = createContext<VaultActions | null>(null);

export const useVault = () => {
  const v = useContext(VaultContext);
  if (!v) throw new Error('VaultContext is missing.');
  return v;
};
