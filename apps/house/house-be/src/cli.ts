/**
 * The admin CLI. It works with no Cloudflare Access, so it can pair the
 * first devices. Run it where the database is:
 *
 *   docker exec house-backend bun src/cli.ts pair kiosk "Hall tablet"
 *   docker exec house-backend bun src/cli.ts pair sensor "Bedroom 1 sensor" bedroom1
 *   docker exec house-backend bun src/cli.ts devices
 *   docker exec house-backend bun src/cli.ts revoke 3
 */

import { validatePairing } from './app';
import { config } from './config';
import { openDatabase } from './db';
import { createDeviceStore } from './devices';

const USAGE = `Usage:
  bun src/cli.ts pair kiosk <name>
  bun src/cli.ts pair sensor <name> <room>
  bun src/cli.ts devices
  bun src/cli.ts revoke <device id>
Rooms: ${config.rooms.map((r) => r.id).join(', ')}`;

const stop = (message: string): never => {
  console.error(message);
  process.exit(1);
};

const devices = createDeviceStore(
  openDatabase(process.env.DB_PATH || './db/house.sqlite'),
);
const [command, ...args] = process.argv.slice(2);
const at = (t: number | null) => (t ? new Date(t).toISOString() : '-');

if (command === 'pair') {
  const [role, name, room] = args;
  const v = validatePairing(config, { role, name, room });
  if ('error' in v) stop(`${v.error}\n${USAGE}`);
  else {
    const p = devices.createPairingCode(
      { house: config.house, ...v },
      Date.now(),
    );
    console.log(`Pairing code: ${p.code}`);
    console.log(`For: ${p.role} "${p.name}"${p.room ? ` in ${p.room}` : ''}`);
    console.log(
      `The code works once, until ${new Date(p.expiresAt).toISOString()}.`,
    );
  }
} else if (command === 'devices') {
  for (const d of devices.list(config.house)) {
    console.log(
      [
        d.id,
        d.role,
        d.room ?? '-',
        d.name,
        `seen ${at(d.lastSeen)}`,
        d.lastIp ?? '-',
        d.imageVersion ?? '-',
        d.revokedAt ? `REVOKED ${at(d.revokedAt)}` : 'active',
      ].join('\t'),
    );
  }
} else if (command === 'revoke') {
  const id = Number(args[0]);
  if (!Number.isInteger(id) || !devices.revoke(config.house, id, Date.now())) {
    stop(`No device with id "${args[0]}".`);
  }
  console.log(`Revoked device ${id}.`);
} else {
  stop(USAGE);
}
