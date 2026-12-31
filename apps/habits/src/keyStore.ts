/**
 * Keeps the data key on this device, in IndexedDB, until sign-out. It is a
 * CryptoKey that no script can read the bytes of (REQ-HABITS-023).
 */

const open = () =>
  new Promise<IDBDatabase>((done, fail) => {
    const r = indexedDB.open('habits', 1);
    r.onupgradeneeded = () => r.result.createObjectStore('keys');
    r.onsuccess = () => done(r.result);
    r.onerror = () => fail(r.error);
  });

const run = async <T>(
  mode: IDBTransactionMode,
  work: (s: IDBObjectStore) => IDBRequest<T>,
) => {
  const db = await open();
  try {
    return await new Promise<T>((done, fail) => {
      const t = db.transaction('keys', mode);
      const r = work(t.objectStore('keys'));
      t.oncomplete = () => done(r.result);
      t.onerror = () => fail(t.error);
      t.onabort = () => fail(t.error);
    });
  } finally {
    db.close();
  }
};

/** Undefined: this device does not have the key. */
export const savedKey = (vaultId: string): Promise<CryptoKey | undefined> =>
  run<CryptoKey | undefined>('readonly', (s) => s.get(vaultId)).catch(
    () => undefined,
  );

/** False: this browser cannot save it, and asks again at the next visit. */
export const saveKey = (vaultId: string, key: CryptoKey) =>
  run('readwrite', (s) => s.put(key, vaultId)).then(
    () => true,
    () => false,
  );

/** Forgets each key but the one of this vault: another person used the device. */
export const keepOnly = async (vaultId: string | null) => {
  const ids = await run('readonly', (s) => s.getAllKeys()).catch(() => []);
  for (const id of ids)
    if (id !== vaultId)
      await run('readwrite', (s) => s.delete(id)).catch(() => undefined);
};

export const forgetKeys = () =>
  run('readwrite', (s) => s.clear()).catch(() => undefined);
