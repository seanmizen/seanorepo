import { randomBytes } from 'node:crypto';
import { mkdirSync } from 'node:fs';
import { readFile, rm, writeFile } from 'node:fs/promises';
import { join } from 'node:path';
import type { Store } from './db';
import type { Media, Reference } from './providers/types';

/**
 * The pictures and sounds of the stories, as files in one directory.
 *
 * The id of a file is 32 random bytes, and GET /api/media/:id needs no
 * session: the id is the permission. An image provider must fetch a
 * character sheet by its URL, and it has no session.
 */
const ID = /^[a-f0-9]{64}$/;

const openMedia = (dir: string, store: Store, publicUrl: string) => {
  mkdirSync(dir, { recursive: true });
  const read = async (id: string): Promise<Media | null> => {
    if (!ID.test(id)) return null;
    const row = store.media(id);
    if (!row) return null;
    return {
      bytes: new Uint8Array(await readFile(join(dir, id))),
      contentType: row.contentType,
    };
  };
  return {
    save: async (media: Media) => {
      const id = randomBytes(32).toString('hex');
      await writeFile(join(dir, id), media.bytes);
      store.addMedia(id, media.contentType);
      return id;
    },
    read,
    remove: async (id: string) => {
      if (!ID.test(id)) return;
      store.removeMedia(id);
      await rm(join(dir, id), { force: true });
    },
    /** The path of the file, for the page. */
    path: (id: string) => `/api/media/${id}`,
    url: (id: string) => `${publicUrl}/api/media/${id}`,
    reference: (name: string, id: string): Reference => ({
      name,
      url: `${publicUrl}/api/media/${id}`,
      dataUri: async () => {
        const media = await read(id);
        if (!media) throw new Error(`The media file ${id} is missing.`);
        return `data:${media.contentType};base64,${Buffer.from(media.bytes).toString('base64')}`;
      },
    }),
  };
};

type MediaStore = ReturnType<typeof openMedia>;

export { openMedia };
export type { MediaStore };
