import { describe, expect, test } from 'bun:test';
import { createAccessVerifier } from './access';
import { buildApp } from './app';
import {
  type Config,
  config,
  isMetric,
  METRICS,
  PANEL_METRICS,
} from './config';
import { openDatabase } from './db';
import { createDeviceStore, PAIRING_TTL_MS } from './devices';
import { createMock } from './mock';
import {
  compareVersions,
  createNetthingsReleases,
  NETTHINGS_CACHE_MS,
} from './netthings';
import {
  BUCKET_MS,
  createReadingStore,
  KEEP_MS,
  RAW_KEEP_MS,
} from './readings';
import { createTabletStore, TOUCH_EVERY_MS } from './tablets';

const MIN = 60_000;
const DAY = 24 * 60 * MIN;
const T0 = Date.UTC(2026, 11, 1, 12, 0, 0);

const setup = (
  opts: {
    mock?: boolean;
    now?: () => number;
    netthings?: ReturnType<typeof createNetthingsReleases>;
  } = {},
) => {
  const db = openDatabase(':memory:');
  const readings = createReadingStore(db);
  const devices = createDeviceStore(db);
  const tablets = createTabletStore(db);
  const mock = opts.mock ? createReadingStore(openDatabase(':memory:')) : null;
  const now = opts.now ?? (() => T0);
  const app = buildApp({
    config,
    readings,
    devices,
    tablets,
    mock,
    devAdmin: true,
    netthings: opts.netthings ?? null,
    now,
  });
  return { app, readings, devices, tablets, db, mock };
};

/** Pairs a device through the HTTP routes and returns its token. */
const pair = async (
  app: ReturnType<typeof setup>['app'],
  body: Record<string, unknown>,
) => {
  const code = await app.inject({
    method: 'POST',
    url: '/api/house/admin/pairing-codes',
    payload: body,
  });
  expect(code.statusCode).toBe(201);
  const res = await app.inject({
    method: 'POST',
    url: '/api/house/pair',
    payload: { code: code.json().code },
  });
  expect(res.statusCode).toBe(201);
  return res.json() as { token: string; device: { id: number } };
};

const auth = (token: string) => ({ authorization: `Bearer ${token}` });

describe('token scope (REQ-HOUSE-005)', () => {
  test('the dashboard needs a kiosk token', async () => {
    const { app } = setup();
    const none = await app.inject({ url: '/api/house/dashboard' });
    expect(none.statusCode).toBe(401);
    const bad = await app.inject({
      url: '/api/house/dashboard',
      headers: auth('hd_nope'),
    });
    expect(bad.statusCode).toBe(401);

    const kiosk = await pair(app, { role: 'kiosk', name: 'Hall tablet' });
    const ok = await app.inject({
      url: '/api/house/dashboard',
      headers: auth(kiosk.token),
    });
    expect(ok.statusCode).toBe(200);
    expect(ok.json().rooms.map((r: { id: string }) => r.id)).toEqual(
      config.rooms.map((r) => r.id),
    );
  });

  test('a sensor token cannot read the dashboard', async () => {
    const { app } = setup();
    const sensor = await pair(app, {
      role: 'sensor',
      name: 'Lounge sensor',
      room: 'lounge',
    });
    const res = await app.inject({
      url: '/api/house/dashboard',
      headers: auth(sensor.token),
    });
    expect(res.statusCode).toBe(403);
  });

  test('a kiosk token cannot post readings', async () => {
    const { app } = setup();
    const kiosk = await pair(app, { role: 'kiosk', name: 'Hall tablet' });
    const res = await app.inject({
      method: 'POST',
      url: '/api/house/readings',
      headers: auth(kiosk.token),
      payload: { temp: 20 },
    });
    expect(res.statusCode).toBe(403);
  });

  test('a sensor posts for its own room only', async () => {
    const { app, readings } = setup();
    const sensor = await pair(app, {
      role: 'sensor',
      name: 'Lounge sensor',
      room: 'lounge',
    });
    const own = await app.inject({
      method: 'POST',
      url: '/api/house/readings',
      headers: auth(sensor.token),
      payload: { temp: 20.5, humidity: 50 },
    });
    expect(own.statusCode).toBe(201);
    expect(own.json().stored).toBe(2);
    expect(
      readings.latest({ house: 'home', room: 'lounge', metric: 'temp' })?.v,
    ).toBe(20.5);

    const other = await app.inject({
      method: 'POST',
      url: '/api/house/readings',
      headers: auth(sensor.token),
      payload: { room: 'bedroom1', temp: 30 },
    });
    expect(other.statusCode).toBe(403);
    expect(
      readings.latest({ house: 'home', room: 'bedroom1', metric: 'temp' }),
    ).toBeNull();
  });

  test('a bad reading stores nothing', async () => {
    const { app, readings } = setup();
    const sensor = await pair(app, {
      role: 'sensor',
      name: 'Lounge sensor',
      room: 'lounge',
    });
    for (const payload of [
      { temp: 20, smell: 3 },
      { temp: '20' },
      { temp: 1e9 },
    ]) {
      const res = await app.inject({
        method: 'POST',
        url: '/api/house/readings',
        headers: auth(sensor.token),
        payload,
      });
      expect(res.statusCode).toBe(400);
    }
    expect(
      readings.latest({ house: 'home', room: 'lounge', metric: 'temp' }),
    ).toBeNull();
  });

  test('a revoked token stops at once', async () => {
    const { app } = setup();
    const kiosk = await pair(app, { role: 'kiosk', name: 'Hall tablet' });
    const revoke = await app.inject({
      method: 'POST',
      url: `/api/house/admin/devices/${kiosk.device.id}/revoke`,
    });
    expect(revoke.statusCode).toBe(200);
    const res = await app.inject({
      url: '/api/house/dashboard',
      headers: auth(kiosk.token),
    });
    expect(res.statusCode).toBe(401);
  });

  test('a token of another house cannot read this house', async () => {
    const db = openDatabase(':memory:');
    const devices = createDeviceStore(db);
    const p = devices.createPairingCode(
      { house: 'next-door', role: 'kiosk', room: null, name: 'Their tablet' },
      T0,
    );
    const r = devices.redeem(p.code, T0);
    if (!r) throw new Error('redeem failed');
    const app = buildApp({
      config,
      readings: createReadingStore(db),
      devices,
      tablets: createTabletStore(db),
      now: () => T0,
    });
    const res = await app.inject({
      url: '/api/house/dashboard',
      headers: auth(r.token),
    });
    expect(res.statusCode).toBe(403);
  });

  test('the database keeps a hash of the token, not the token', async () => {
    const db = openDatabase(':memory:');
    const devices = createDeviceStore(db);
    const p = devices.createPairingCode(
      { house: 'home', role: 'kiosk', room: null, name: 'Tablet' },
      T0,
    );
    const r = devices.redeem(p.code, T0);
    if (!r) throw new Error('redeem failed');
    const dump = JSON.stringify(db.query('SELECT * FROM devices').all());
    expect(dump).not.toContain(r.token);
    const codes = JSON.stringify(db.query('SELECT * FROM pairing_codes').all());
    expect(codes).not.toContain(p.code.replace('-', ''));
  });
});

describe('the public route (REQ-HOUSE-009)', () => {
  test('needs no token and has no room data', async () => {
    const { app } = setup({ mock: true });
    const res = await app.inject({ url: '/api/house/public' });
    expect(res.statusCode).toBe(200);
    const body = res.json();
    expect(body.rooms).toEqual([]);
    expect(body.transit.station).toBe(config.transit.station.name);
    expect(typeof body.now).toBe('number');
  });
});

describe('pairing codes (REQ-HOUSE-006)', () => {
  test('a code works once', async () => {
    const { devices } = setup();
    const p = devices.createPairingCode(
      { house: 'home', role: 'kiosk', room: null, name: 'Tablet' },
      T0,
    );
    expect(devices.redeem(p.code.toLowerCase(), T0 + 1000)).not.toBeNull();
    expect(devices.redeem(p.code, T0 + 2000)).toBeNull();
  });

  test('a code stops after its time', async () => {
    const { devices } = setup();
    const p = devices.createPairingCode(
      { house: 'home', role: 'kiosk', room: null, name: 'Tablet' },
      T0,
    );
    expect(devices.redeem(p.code, T0 + PAIRING_TTL_MS)).toBeNull();
  });

  test('a sensor code needs a room in config.json', async () => {
    const { app } = setup();
    const res = await app.inject({
      method: 'POST',
      url: '/api/house/admin/pairing-codes',
      payload: { role: 'sensor', name: 'x', room: 'garage' },
    });
    expect(res.statusCode).toBe(400);
  });

  test('too many attempts get 429', async () => {
    const { app } = setup();
    let last = 0;
    for (let i = 0; i < 11; i++) {
      const res = await app.inject({
        method: 'POST',
        url: '/api/house/pair',
        payload: { code: 'AAAA-AAAA' },
      });
      last = res.statusCode;
    }
    expect(last).toBe(429);
  });
});

describe('admin routes (REQ-HOUSE-007)', () => {
  test('with no Access and no dev flag, the admin routes answer 503', async () => {
    const db = openDatabase(':memory:');
    const app = buildApp({
      config,
      readings: createReadingStore(db),
      devices: createDeviceStore(db),
      tablets: createTabletStore(db),
    });
    const res = await app.inject({ url: '/api/house/admin/devices' });
    expect(res.statusCode).toBe(503);
  });

  const makeJwt = async (
    key: CryptoKey,
    kid: string,
    payload: Record<string, unknown>,
  ) => {
    const enc = (o: unknown) =>
      Buffer.from(JSON.stringify(o)).toString('base64url');
    const head = `${enc({ alg: 'RS256', kid, typ: 'JWT' })}.${enc(payload)}`;
    const sig = await crypto.subtle.sign(
      'RSASSA-PKCS1-v1_5',
      key,
      new TextEncoder().encode(head),
    );
    return `${head}.${Buffer.from(sig).toString('base64url')}`;
  };

  test('the Access JWT must have a good signature, aud, issuer and time', async () => {
    const pair = (await crypto.subtle.generateKey(
      {
        name: 'RSASSA-PKCS1-v1_5',
        modulusLength: 2048,
        publicExponent: new Uint8Array([1, 0, 1]),
        hash: 'SHA-256',
      },
      true,
      ['sign', 'verify'],
    )) as CryptoKeyPair;
    const other = (await crypto.subtle.generateKey(
      {
        name: 'RSASSA-PKCS1-v1_5',
        modulusLength: 2048,
        publicExponent: new Uint8Array([1, 0, 1]),
        hash: 'SHA-256',
      },
      true,
      ['sign', 'verify'],
    )) as CryptoKeyPair;
    const jwk = await crypto.subtle.exportKey('jwk', pair.publicKey);
    let fetches = 0;
    const access = createAccessVerifier({
      teamDomain: 'team.cloudflareaccess.com',
      aud: 'the-aud',
      now: () => T0,
      fetchFn: async (url) => {
        fetches++;
        expect(url).toBe(
          'https://team.cloudflareaccess.com/cdn-cgi/access/certs',
        );
        return Response.json({ keys: [{ ...jwk, kid: 'k1' }] });
      },
    });
    const db = openDatabase(':memory:');
    const app = buildApp({
      config,
      readings: createReadingStore(db),
      devices: createDeviceStore(db),
      tablets: createTabletStore(db),
      access,
      now: () => T0,
    });
    const good = {
      aud: ['the-aud'],
      iss: 'https://team.cloudflareaccess.com',
      email: 'sean@example.com',
      exp: T0 / 1000 + 600,
      nbf: T0 / 1000 - 10,
    };
    const call = async (jwt?: string) =>
      (
        await app.inject({
          url: '/api/house/admin/me',
          headers: jwt ? { 'cf-access-jwt-assertion': jwt } : {},
        })
      ).statusCode;

    expect(await call(await makeJwt(pair.privateKey, 'k1', good))).toBe(200);
    expect(await call()).toBe(401);
    expect(await call('a.b.c')).toBe(401);
    expect(await call(await makeJwt(other.privateKey, 'k1', good))).toBe(401);
    expect(
      await call(await makeJwt(pair.privateKey, 'k1', { ...good, aud: ['x'] })),
    ).toBe(401);
    expect(
      await call(
        await makeJwt(pair.privateKey, 'k1', { ...good, iss: 'https://evil' }),
      ),
    ).toBe(401);
    expect(
      await call(
        await makeJwt(pair.privateKey, 'k1', { ...good, exp: T0 / 1000 - 120 }),
      ),
    ).toBe(401);
    expect(fetches).toBe(1);
  });
});

describe('rollup (REQ-HOUSE-002, REQ-HOUSE-003)', () => {
  const key = { house: 'home', room: 'lounge', metric: 'temp' };

  test('old raw readings become 15-minute buckets', () => {
    const db = openDatabase(':memory:');
    const store = createReadingStore(db);
    const old = T0 - RAW_KEEP_MS - DAY;
    const bucket = Math.floor(old / BUCKET_MS) * BUCKET_MS;
    store.add(key, 10, bucket + 1 * MIN);
    store.add(key, 20, bucket + 5 * MIN);
    store.add(key, 30, bucket + 14 * MIN);
    store.add(key, 99, bucket + BUCKET_MS); // the next bucket
    store.add(key, 21, T0 - MIN); // recent: stays raw

    expect(store.rollup(T0)).toBe(4);
    const rows = db
      .query(
        'SELECT bucket, mean, min, max, count FROM readings_15m ORDER BY bucket',
      )
      .all();
    expect(rows).toEqual([
      { bucket, mean: 20, min: 10, max: 30, count: 3 },
      { bucket: bucket + BUCKET_MS, mean: 99, min: 99, max: 99, count: 1 },
    ]);
    const raw = db.query('SELECT v FROM readings').all();
    expect(raw).toEqual([{ v: 21 }]);
    // A second rollup changes nothing.
    expect(store.rollup(T0)).toBe(0);
  });

  test('a late reading merges into its bucket by count', () => {
    const db = openDatabase(':memory:');
    const store = createReadingStore(db);
    const bucket = Math.floor((T0 - RAW_KEEP_MS - DAY) / BUCKET_MS) * BUCKET_MS;
    store.add(key, 10, bucket);
    store.add(key, 20, bucket + MIN);
    store.rollup(T0);
    store.add(key, 40, bucket + 2 * MIN);
    store.rollup(T0);
    expect(
      db.query('SELECT mean, min, max, count FROM readings_15m').get(),
    ).toEqual({ mean: 70 / 3, min: 10, max: 40, count: 3 });
  });

  test('buckets older than 10 years are deleted', () => {
    const db = openDatabase(':memory:');
    const store = createReadingStore(db);
    store.add(key, 1, T0 - KEEP_MS - DAY);
    store.add(key, 2, T0 - KEEP_MS + DAY);
    store.rollup(T0);
    const rows = db.query('SELECT mean FROM readings_15m').all();
    expect(rows).toEqual([{ mean: 2 }]);
  });

  test('the series mixes raw readings and buckets', () => {
    const db = openDatabase(':memory:');
    const store = createReadingStore(db);
    const start = T0 - RAW_KEEP_MS - 2 * DAY;
    const end = T0;
    store.add(key, 10, start + 1000);
    store.add(key, 30, start + 2000);
    store.add(key, 50, end - 1000);
    store.rollup(T0);
    const s = store.series(key, start, end, 4);
    expect(s[0]).toBe(20);
    expect(s[1]).toBeNull();
    expect(s[3]).toBe(50);
    expect(store.latest(key)?.v).toBe(50);
  });
});

describe('mock mode (REQ-HOUSE-008)', () => {
  test('a room with no real data shows the mock data', async () => {
    const { app, mock } = setup({ mock: true });
    if (!mock) throw new Error('no mock store');
    createMock(mock, 'home', config.rooms, () => 0.5).backfill(
      T0 - 2 * 3600_000,
      T0,
    );
    const kiosk = await pair(app, { role: 'kiosk', name: 'Tablet' });
    const sensor = await pair(app, {
      role: 'sensor',
      name: 'Lounge sensor',
      room: 'lounge',
    });
    await app.inject({
      method: 'POST',
      url: '/api/house/readings',
      headers: auth(sensor.token),
      payload: { temp: 42, humidity: 40 },
    });
    const body = (
      await app.inject({
        url: '/api/house/dashboard',
        headers: auth(kiosk.token),
      })
    ).json();
    const lounge = body.rooms.find((r: { id: string }) => r.id === 'lounge');
    const hall = body.rooms.find((r: { id: string }) => r.id === 'hallway');
    expect(lounge.mock).toBe(false);
    expect(lounge.metrics[0].now).toBe(42);
    expect(hall.mock).toBe(true);
    expect(hall.metrics[0].now).not.toBeNull();
  });

  test('the config has the rooms of the panel', () => {
    const c: Config = config;
    expect(c.rooms.map((r) => r.name)).toEqual([
      'Lounge',
      'Hallway',
      'Bedroom 1',
    ]);
  });
});

describe('SEN6x metrics (REQ-HOUSE-014)', () => {
  test('the backend knows each SEN6x output', () => {
    for (const m of [
      'temp',
      'humidity',
      'co2',
      'voc',
      'nox',
      'pm1',
      'pm25',
      'pm4',
      'pm10',
      'hcho',
    ]) {
      expect(isMetric(m)).toBe(true);
    }
    // VOC and NOx are Sensirion indexes, not ppb.
    expect(METRICS.voc.unit).toBe('idx');
    expect(METRICS.nox.unit).toBe('idx');
    expect(METRICS.hcho.unit).toBe('ppb');
    // HCHO is only on the SEN68 and SEN69C, so no room lists it.
    expect(config.rooms.some((r) => r.metrics.includes('hcho'))).toBe(false);
  });

  test('a sensor posts the new metrics', async () => {
    const { app, readings } = setup();
    const sensor = await pair(app, {
      role: 'sensor',
      name: 'Bedroom sensor',
      room: 'bedroom1',
    });
    const res = await app.inject({
      method: 'POST',
      url: '/api/house/readings',
      headers: auth(sensor.token),
      payload: { pm1: 3, pm4: 7, nox: 1, hcho: 12 },
    });
    expect(res.statusCode).toBe(201);
    expect(res.json().stored).toBe(4);
    expect(
      readings.latest({ house: 'home', room: 'bedroom1', metric: 'nox' })?.v,
    ).toBe(1);
  });

  test('the panel gets its six metrics, the web dashboard gets all', async () => {
    const { app } = setup();
    const sensor = await pair(app, {
      role: 'sensor',
      name: 'Bedroom sensor',
      room: 'bedroom1',
    });
    await app.inject({
      method: 'POST',
      url: '/api/house/readings',
      headers: auth(sensor.token),
      payload: { temp: 20, pm1: 3, nox: 2, hcho: 12 },
    });
    const dash = (
      await app.inject({ url: '/api/house/admin/dashboard' })
    ).json();
    const panel = dash.rooms.find((r: { id: string }) => r.id === 'bedroom1');
    expect(panel.metrics.map((m: { metric: string }) => m.metric)).toEqual([
      ...PANEL_METRICS,
    ]);

    const rooms = (await app.inject({ url: '/api/house/admin/rooms' })).json()
      .rooms;
    const web = rooms.find((r: { id: string }) => r.id === 'bedroom1');
    const names = web.metrics.map((m: { metric: string }) => m.metric);
    // The metrics in config.json, and HCHO because the sensor posted it.
    expect(names).toEqual([
      ...(config.rooms.find((r) => r.id === 'bedroom1')?.metrics ?? []),
      'hcho',
    ]);
    expect(
      web.metrics.find((m: { metric: string }) => m.metric === 'nox').now,
    ).toBe(2);
  });

  test('the mock data keeps VOC and NOx in the index range', () => {
    const store = createReadingStore(openDatabase(':memory:'));
    createMock(store, 'home', config.rooms).backfill(T0 - DAY, T0);
    for (const metric of ['voc', 'nox']) {
      const s = store.series(
        { house: 'home', room: 'bedroom1', metric },
        T0 - DAY,
        T0 + 1,
        96,
      );
      for (const v of s) {
        expect(v).not.toBeNull();
        expect(v as number).toBeGreaterThanOrEqual(1);
        expect(v as number).toBeLessThanOrEqual(500);
      }
    }
  });
});

describe('web dashboard readings (REQ-HOUSE-015)', () => {
  test('the readings of a room over a time range', async () => {
    const { app, readings } = setup();
    for (let i = 0; i < 4; i++) {
      readings.add(
        { house: 'home', room: 'lounge', metric: 'temp' },
        20 + i,
        T0 - 3600_000 + i * 15 * MIN,
      );
    }
    const res = await app.inject({
      url: `/api/house/admin/readings?room=lounge&from=${T0 - 3600_000}&to=${T0}&points=4`,
    });
    expect(res.statusCode).toBe(200);
    const body = res.json();
    expect(body.times).toEqual(
      [0, 1, 2, 3].map((i) => T0 - 3600_000 + i * 15 * MIN),
    );
    const temp = body.metrics.find(
      (m: { metric: string }) => m.metric === 'temp',
    );
    expect(temp.values).toEqual([20, 21, 22, 23]);
    expect(temp.unit).toBe('°C');
  });

  test('a bad room or range gets 404 or 400', async () => {
    const { app } = setup();
    const room = await app.inject({
      url: '/api/house/admin/readings?room=attic',
    });
    expect(room.statusCode).toBe(404);
    const range = await app.inject({
      url: `/api/house/admin/readings?room=lounge&from=${T0}&to=${T0 - 1}`,
    });
    expect(range.statusCode).toBe(400);
    const points = await app.inject({
      url: '/api/house/admin/readings?room=lounge&points=99999',
    });
    expect(points.statusCode).toBe(400);
  });

  test('the readings route needs Cloudflare Access (REQ-HOUSE-007)', async () => {
    const db = openDatabase(':memory:');
    const app = buildApp({
      config,
      readings: createReadingStore(db),
      devices: createDeviceStore(db),
      tablets: createTabletStore(db),
    });
    for (const url of [
      '/api/house/admin/readings?room=lounge',
      '/api/house/admin/rooms',
    ]) {
      expect((await app.inject({ url })).statusCode).toBe(503);
    }
  });
});

// ---- netthings tablet updates ----------------------------------------------

const SIG = `${'A'.repeat(86)}==`;
const URGENT_SIG = `${'B'.repeat(86)}==`;
const SHA = 'ab'.repeat(32);
const DL = 'https://github.com/seanmizen/seanorepo/releases/download';

/** A GitHub release of the netthings image, as the releases API gives it. */
const ghRelease = (
  tag: string,
  opts: {
    draft?: boolean;
    prerelease?: boolean;
    assets?: boolean;
    /** Adds kernel.itb.urgent.sig. 'bad': the fake GitHub gives no
     * signature in it. */
    urgent?: boolean | 'bad';
  } = {},
) => ({
  tag_name: tag,
  draft: opts.draft ?? false,
  prerelease: opts.prerelease ?? false,
  published_at: '2026-12-05T10:00:00Z',
  assets:
    opts.assets === false
      ? []
      : [
          {
            name: 'kernel.itb',
            size: 9_000_000,
            digest: `sha256:${SHA}`,
            browser_download_url: `${DL}/${tag}/kernel.itb`,
          },
          {
            name: 'kernel.itb.sig',
            size: 88,
            digest: 'sha256:00',
            browser_download_url: `${DL}/${tag}/kernel.itb.sig`,
          },
          ...(opts.urgent
            ? [
                {
                  name: 'kernel.itb.urgent.sig',
                  size: 88,
                  digest: 'sha256:00',
                  browser_download_url: `${DL}/${tag}/kernel.itb.urgent.sig${opts.urgent === 'bad' ? '.bad' : ''}`,
                },
              ]
            : []),
        ],
});

/** A fetch that gives `releases` for the list, and SIG for each .sig. */
const fakeGitHub = (releases: unknown[]) => {
  const calls: string[] = [];
  const state = { releases, fail: false };
  const fetchFn = (async (url: string) => {
    calls.push(String(url));
    if (state.fail) return new Response('no', { status: 502 });
    if (String(url).startsWith('https://api.github.com/')) {
      return Response.json(state.releases);
    }
    if (String(url).endsWith('/kernel.itb.sig'))
      return new Response(`${SIG}\n`);
    if (String(url).endsWith('/kernel.itb.urgent.sig'))
      return new Response(`${URGENT_SIG}\n`);
    if (String(url).endsWith('/kernel.itb.urgent.sig.bad'))
      return new Response('not a signature\n');
    return new Response('not found', { status: 404 });
  }) as unknown as typeof fetch;
  return { calls, state, fetchFn };
};

const netthingsApp = (releases: unknown[], clock = { t: T0 }) => {
  const gh = fakeGitHub(releases);
  const warnings: string[] = [];
  const netthings = createNetthingsReleases({
    repo: 'seanmizen/seanorepo',
    log: { warn: (m) => warnings.push(m) },
    fetchFn: gh.fetchFn,
    now: () => clock.t,
  });
  return { ...setup({ netthings, now: () => clock.t }), gh, warnings, clock };
};

describe('netthings manifest (REQ-HOUSE-025)', () => {
  test('the newest complete netthings-v* release, with no token', async () => {
    const { app, warnings } = netthingsApp([
      ghRelease('swindowzig-v9.0.0'),
      ghRelease('netthings-v0.9.0'),
      ghRelease('netthings-v0.11.0', { draft: true }),
      ghRelease('netthings-v0.12.0', { prerelease: true }),
      ghRelease('netthings-v0.10.1', { assets: false }),
      ghRelease('netthings-v0.10.0'),
      ghRelease('netthings-v0.2.0'),
      ghRelease('netthings-v1.0.0-rc1'),
    ]);
    const res = await app.inject({ url: '/api/house/netthings/latest' });
    expect(res.statusCode).toBe(200);
    expect(res.json() as unknown).toEqual({
      version: 'v0.10.0',
      tag: 'netthings-v0.10.0',
      url: `${DL}/netthings-v0.10.0/kernel.itb`,
      size: 9_000_000,
      sha256: SHA,
      sig: SIG,
      publishedAt: '2026-12-05T10:00:00Z',
    });
    // v0.10.1 has no assets yet (release.sh still sends them).
    expect(warnings.some((w) => w.includes('netthings-v0.10.1'))).toBe(true);
  });

  test('?format=text gives one "name value" line each, for the tablet', async () => {
    const { app } = netthingsApp([ghRelease('netthings-v0.1.5')]);
    const res = await app.inject({
      url: '/api/house/netthings/latest?format=text',
    });
    expect(res.statusCode).toBe(200);
    expect(res.headers['content-type']).toStartWith('text/plain');
    expect(res.body).toBe(
      [
        'version v0.1.5',
        `url ${DL}/netthings-v0.1.5/kernel.itb`,
        'size 9000000',
        `sha256 ${SHA}`,
        `sig ${SIG}`,
        '',
      ].join('\n'),
    );
  });

  test('an urgent release gives its urgent-sig line (REQ-NETTHINGS-023)', async () => {
    const { app } = netthingsApp([
      ghRelease('netthings-v0.1.6', { urgent: true }),
    ]);
    const res = await app.inject({
      url: '/api/house/netthings/latest?format=text',
    });
    expect(res.body).toBe(
      [
        'version v0.1.6',
        `url ${DL}/netthings-v0.1.6/kernel.itb`,
        'size 9000000',
        `sha256 ${SHA}`,
        `sig ${SIG}`,
        `urgent-sig ${URGENT_SIG}`,
        '',
      ].join('\n'),
    );
    const json = await app.inject({ url: '/api/house/netthings/latest' });
    expect(json.json().urgentSig).toBe(URGENT_SIG);
  });

  test('a bad urgent signature: the release stays, not urgent', async () => {
    const { app, warnings } = netthingsApp([
      ghRelease('netthings-v0.1.6', { urgent: 'bad' }),
    ]);
    const res = await app.inject({
      url: '/api/house/netthings/latest?format=text',
    });
    expect(res.body).toContain('version v0.1.6\n');
    expect(res.body).toContain(`sig ${SIG}\n`);
    expect(res.body).not.toContain('urgent-sig');
    expect(warnings.some((w) => w.includes('not urgent'))).toBe(true);
  });

  test('no release gives version none', async () => {
    const { app } = netthingsApp([ghRelease('swindowzig-v0.1.0')]);
    const json = await app.inject({ url: '/api/house/netthings/latest' });
    expect(json.json() as unknown).toEqual({ version: null });
    const text = await app.inject({
      url: '/api/house/netthings/latest?format=text',
    });
    expect(text.body).toBe('version none\n');
  });

  test('GitHub gets one call in each cache time, and an error keeps the last answer', async () => {
    const { app, gh, clock } = netthingsApp([ghRelease('netthings-v0.1.5')]);
    const get = () => app.inject({ url: '/api/house/netthings/latest' });
    await Promise.all([get(), get(), get()]);
    const listCalls = () =>
      gh.calls.filter((u) => u.startsWith('https://api.github.com/')).length;
    expect(listCalls()).toBe(1);
    clock.t += NETTHINGS_CACHE_MS - 1;
    await get();
    expect(listCalls()).toBe(1);

    // A new release shows after the cache time. Its signature is fetched
    // once.
    gh.state.releases = [
      ghRelease('netthings-v0.1.6'),
      ghRelease('netthings-v0.1.5'),
    ];
    clock.t += 2;
    expect((await get()).json().version).toBe('v0.1.6');
    expect(listCalls()).toBe(2);

    gh.state.fail = true;
    clock.t += NETTHINGS_CACHE_MS;
    const stale = await get();
    expect(stale.statusCode).toBe(200);
    expect(stale.json().version).toBe('v0.1.6');
  });

  test('with no answer from GitHub and nothing in the cache, 503', async () => {
    const { app, gh } = netthingsApp([]);
    gh.state.fail = true;
    const res = await app.inject({ url: '/api/house/netthings/latest' });
    expect(res.statusCode).toBe(503);
  });

  test('with no release source set, 503', async () => {
    const { app } = setup();
    const res = await app.inject({ url: '/api/house/netthings/latest' });
    expect(res.statusCode).toBe(503);
  });

  test('versions compare as numbers', () => {
    expect(compareVersions('v0.10.0', 'v0.9.9')).toBeGreaterThan(0);
    expect(compareVersions('v1.0.0', 'v0.99.99')).toBeGreaterThan(0);
    expect(compareVersions('v0.1.5', 'v0.1.5')).toBe(0);
    expect(compareVersions('v0.1.4', 'v0.1.5')).toBeLessThan(0);
  });
});

describe('the image version of each tablet (REQ-HOUSE-026)', () => {
  test('hello keeps the version, and the devices list shows it', async () => {
    const { app } = setup();
    const kiosk = await pair(app, { role: 'kiosk', name: 'Hall tablet' });
    const hello = await app.inject({
      url: '/api/house/hello?ip=10.9.8.155&version=v0.1.4%2B1',
      headers: auth(kiosk.token),
    });
    expect(hello.statusCode).toBe(200);
    const list = await app.inject({ url: '/api/house/admin/devices' });
    const d = list
      .json()
      .devices.find((x: { id: number }) => x.id === kiosk.device.id);
    expect(d.imageVersion).toBe('v0.1.4+1');
    expect(d.lastIp).toBe('10.9.8.155');

    // A bad version changes nothing. A hello with no version keeps it.
    await app.inject({
      url: '/api/house/hello?ip=10.9.8.156&version=v0.1.4;drop',
      headers: auth(kiosk.token),
    });
    const again = await app.inject({ url: '/api/house/admin/devices' });
    const d2 = again
      .json()
      .devices.find((x: { id: number }) => x.id === kiosk.device.id);
    expect(d2.imageVersion).toBe('v0.1.4+1');
    expect(d2.lastIp).toBe('10.9.8.156');
  });

  test('a device with no token is not listed', async () => {
    const { app } = setup();
    const res = await app.inject({
      url: '/api/house/hello?ip=10.9.8.155&version=v0.1.4',
    });
    expect(res.statusCode).toBe(401);
    const list = await app.inject({ url: '/api/house/admin/devices' });
    expect(list.json().devices).toEqual([]);
  });

  test('an old database gets the image_version column', () => {
    const db = openDatabase(':memory:');
    db.run(`CREATE TABLE devices (
      id INTEGER PRIMARY KEY AUTOINCREMENT, house TEXT NOT NULL,
      role TEXT NOT NULL, room TEXT, name TEXT NOT NULL,
      token_hash TEXT NOT NULL UNIQUE, created_at INTEGER NOT NULL,
      last_seen INTEGER, last_ip TEXT, revoked_at INTEGER)`);
    db.run(
      "INSERT INTO devices (house, role, name, token_hash, created_at) VALUES ('home', 'kiosk', 'Old', 'h', 1)",
    );
    const store = createDeviceStore(db);
    expect(store.list('home')[0].imageVersion).toBeNull();
    store.touch(1, 2, undefined, 'v0.1.5');
    expect(store.list('home')[0].imageVersion).toBe('v0.1.5');
  });
});

describe('the netthings tablet register (REQ-HOUSE-028)', () => {
  const tabletsOf = async (app: ReturnType<typeof setup>['app']) =>
    (await app.inject({ url: '/api/house/admin/tablets' })).json().tablets;

  test('the update check is a check-in: id, first seen, last seen, version, no IP', async () => {
    const clock = { t: T0 };
    const { app, db } = netthingsApp([ghRelease('netthings-v0.1.5')], clock);
    const check = (q: string) =>
      app.inject({
        url: `/api/house/netthings/latest?format=text${q}`,
        headers: { 'cf-connecting-ip': '203.0.113.9' },
      });
    expect((await check('&id=aaaa&version=v0.1.4%2B1')).statusCode).toBe(200);
    clock.t += 6 * 3600_000;
    await check('&id=aaaa&version=v0.1.5');
    await check('&id=bbbb&version=v0.1.5');
    expect(await tabletsOf(app)).toEqual([
      {
        id: 'aaaa',
        firstSeen: T0,
        lastSeen: T0 + 6 * 3600_000,
        version: 'v0.1.5',
        label: '',
        flags: [],
        health: null,
      },
      {
        id: 'bbbb',
        firstSeen: T0 + 6 * 3600_000,
        lastSeen: T0 + 6 * 3600_000,
        version: 'v0.1.5',
        label: '',
        flags: [],
        health: null,
      },
    ]);
    // No column and no value holds the address.
    const dump = JSON.stringify(
      db.query('SELECT * FROM netthings_tablets').all(),
    );
    expect(dump).not.toContain('203.0.113.9');
    const cols = db
      .query<{ name: string }, []>('PRAGMA table_info(netthings_tablets)')
      .all()
      .map((c) => c.name);
    expect(cols.some((c) => c.includes('ip'))).toBe(false);
  });

  test('a bad id is not kept, a bad version keeps the last one', async () => {
    const clock = { t: T0 };
    const { app } = netthingsApp([ghRelease('netthings-v0.1.5')], clock);
    for (const id of ['AAAA', 'aaa', 'aaaaa', 'zzzz', '../x']) {
      await app.inject({
        url: `/api/house/netthings/latest?id=${encodeURIComponent(id)}`,
      });
    }
    expect(await tabletsOf(app)).toEqual([]);
    await app.inject({
      url: '/api/house/netthings/latest?id=aaaa&version=v0.1.4',
    });
    clock.t += TOUCH_EVERY_MS + 1;
    await app.inject({
      url: '/api/house/netthings/latest?id=aaaa&version=v0.1.4;drop',
    });
    const [t] = await tabletsOf(app);
    expect(t.version).toBe('v0.1.4');
    expect(t.lastSeen).toBe(T0 + TOUCH_EVERY_MS + 1);
  });

  test('the health report of a check-in is kept: uptime, panel restarts, last reason (REQ-HOUSE-058)', async () => {
    const clock = { t: T0 };
    const { app } = netthingsApp([ghRelease('netthings-v0.1.5')], clock);
    const check = (q: string) =>
      app.inject({ url: `/api/house/netthings/latest?format=text${q}` });
    await check(
      '&id=aaaa&version=v0.1.5&up=93784&pr=3&why=hang-fetch-dashboard',
    );
    expect((await tabletsOf(app))[0].health).toEqual({
      uptimeS: 93784,
      panelRestarts: 3,
      lastRestartReason: 'hang-fetch-dashboard',
    });
    // The next report: no restart since the start. The old reason goes.
    clock.t += 15 * 60_000;
    await check('&id=aaaa&version=v0.1.5&up=120&pr=0');
    expect((await tabletsOf(app))[0].health).toEqual({
      uptimeS: 120,
      panelRestarts: 0,
      lastRestartReason: null,
    });
    // A check-in with no report (an older image) keeps the last report.
    clock.t += 15 * 60_000;
    await check('&id=aaaa&version=v0.1.5');
    expect((await tabletsOf(app))[0].health?.uptimeS).toBe(120);
  });

  test('a bad health report is not kept, a bad reason is dropped (REQ-HOUSE-058)', async () => {
    const clock = { t: T0 };
    const { app } = netthingsApp([ghRelease('netthings-v0.1.5')], clock);
    const check = (q: string) =>
      app.inject({ url: `/api/house/netthings/latest?format=text${q}` });
    for (const q of [
      '&up=-1&pr=0',
      '&up=1.5&pr=0',
      '&up=abc&pr=0',
      '&up=99999999999&pr=0',
      '&up=10&pr=-2',
      '&up=10',
      '&pr=1',
      '&up=10&pr=10000000',
    ]) {
      clock.t += 15 * 60_000;
      await check(`&id=aaaa${q}`);
      expect((await tabletsOf(app))[0].health).toBeNull();
    }
    for (const why of [
      'Hang',
      'a'.repeat(41),
      'x%26y%3Dz',
      '<script>',
      '%E2%9C%93',
      '',
    ]) {
      clock.t += 15 * 60_000;
      await check(`&id=aaaa&up=10&pr=1&why=${why}`);
      expect((await tabletsOf(app))[0].health).toEqual({
        uptimeS: 10,
        panelRestarts: 1,
        lastRestartReason: null,
      });
    }
  });

  test('a register of an older release gets the health columns, and its rows stay (REQ-HOUSE-058)', () => {
    const db = openDatabase(':memory:');
    db.run(`CREATE TABLE netthings_tablets (
      id TEXT PRIMARY KEY, first_seen INTEGER NOT NULL,
      last_seen INTEGER NOT NULL, version TEXT,
      label TEXT NOT NULL DEFAULT '', flags TEXT NOT NULL DEFAULT '[]')`);
    db.run(
      "INSERT INTO netthings_tablets VALUES ('aaaa', 1, 2, 'v0.1.4', 'Hall', '[\"show-id\"]')",
    );
    const store = createTabletStore(db);
    // Twice: the second start adds no column.
    createTabletStore(db);
    expect(store.get('aaaa')).toEqual({
      id: 'aaaa',
      firstSeen: 1,
      lastSeen: 2,
      version: 'v0.1.4',
      label: 'Hall',
      flags: ['show-id'],
      health: null,
    });
    store.checkIn('aaaa', 'v0.1.5', T0, {
      uptimeS: 5,
      panelRestarts: 1,
      lastRestartReason: 'exit-1',
    });
    expect(store.get('aaaa')?.health).toEqual({
      uptimeS: 5,
      panelRestarts: 1,
      lastRestartReason: 'exit-1',
    });
    expect(store.get('aaaa')?.label).toBe('Hall');
  });

  test('a check-in is kept when the release source is not set', async () => {
    const { app } = setup();
    const res = await app.inject({
      url: '/api/house/netthings/latest?id=aaaa&version=v0.1.4',
    });
    expect(res.statusCode).toBe(503);
    expect((await tabletsOf(app)).map((t: { id: string }) => t.id)).toEqual([
      'aaaa',
    ]);
  });

  test('the store writes last_seen at most once a minute, but a new version at once', () => {
    const store = createTabletStore(openDatabase(':memory:'));
    store.checkIn('aaaa', 'v0.1.4', T0);
    store.checkIn('aaaa', 'v0.1.4', T0 + 1000);
    expect(store.get('aaaa')?.lastSeen).toBe(T0);
    store.checkIn('aaaa', 'v0.1.5', T0 + 2000);
    expect(store.get('aaaa')).toMatchObject({
      lastSeen: T0 + 2000,
      version: 'v0.1.5',
    });
    store.checkIn('aaaa', null, T0 + 2000 + TOUCH_EVERY_MS + 1);
    expect(store.get('aaaa')).toMatchObject({
      firstSeen: T0,
      lastSeen: T0 + 2000 + TOUCH_EVERY_MS + 1,
      version: 'v0.1.5',
    });
  });
});

describe('the flags of each tablet (REQ-HOUSE-029, REQ-HOUSE-030)', () => {
  const edit = (
    app: ReturnType<typeof setup>['app'],
    id: string,
    payload: unknown,
  ) =>
    app.inject({
      method: 'POST',
      url: `/api/house/admin/tablets/${id}`,
      payload: payload as Record<string, unknown>,
    });

  test('Sean sets a label and flags, and the config route gives the flags with no token', async () => {
    const { app } = setup();
    await app.inject({ url: '/api/house/netthings/latest?id=aaaa' });
    const res = await edit(app, 'aaaa', {
      label: ' test label ',
      flags: ['show-id', 'beta', 'show-id'],
    });
    expect(res.statusCode).toBe(200);
    expect(res.json()).toMatchObject({
      id: 'aaaa',
      label: 'test label',
      flags: ['beta', 'show-id'],
    });
    const cfg = await app.inject({
      url: '/api/house/netthings/config?id=aaaa',
    });
    expect(cfg.statusCode).toBe(200);
    expect(cfg.json() as unknown).toEqual({
      id: 'aaaa',
      flags: ['beta', 'show-id'],
    });
    // A label change keeps the flags.
    await edit(app, 'aaaa', { label: '' });
    const list = await app.inject({ url: '/api/house/admin/tablets' });
    expect(list.json().tablets[0]).toMatchObject({
      label: '',
      flags: ['beta', 'show-id'],
    });
    expect(
      list.json().knownFlags.map((f: { name: string }) => f.name),
    ).toContain('show-id');
  });

  test('an unknown id gets no flags, a bad id gets 400', async () => {
    const { app } = setup();
    const unknown = await app.inject({
      url: '/api/house/netthings/config?id=cccc',
    });
    expect(unknown.statusCode).toBe(200);
    expect(unknown.json() as unknown).toEqual({ id: 'cccc', flags: [] });
    for (const q of ['', '?id=', '?id=CCCC', '?id=cccc0']) {
      const bad = await app.inject({ url: `/api/house/netthings/config${q}` });
      expect(bad.statusCode).toBe(400);
    }
  });

  test('the backend refuses bad edits, and gives 404 for an id that has not checked in', async () => {
    const { app } = setup();
    expect((await edit(app, 'aaaa', { label: 'x' })).statusCode).toBe(404);
    expect((await edit(app, 'nope', { label: 'x' })).statusCode).toBe(404);
    await app.inject({ url: '/api/house/netthings/latest?id=aaaa' });
    for (const body of [
      { flags: 'show-id' },
      { flags: ['Show-Id'] },
      { flags: ['a b'] },
      { flags: ['-x'] },
      { flags: Array.from({ length: 17 }, (_, i) => `f${i}`) },
      { label: 'x'.repeat(61) },
      { label: 5 },
    ]) {
      expect((await edit(app, 'aaaa', body)).statusCode).toBe(400);
    }
  });

  test('the tablet routes need Access', async () => {
    const db = openDatabase(':memory:');
    const app = buildApp({
      config,
      readings: createReadingStore(db),
      devices: createDeviceStore(db),
      tablets: createTabletStore(db),
    });
    expect(
      (await app.inject({ url: '/api/house/admin/tablets' })).statusCode,
    ).toBe(503);
    expect(
      (
        await app.inject({
          method: 'POST',
          url: '/api/house/admin/tablets/aaaa',
          payload: { label: 'x' },
        })
      ).statusCode,
    ).toBe(503);
  });
});
