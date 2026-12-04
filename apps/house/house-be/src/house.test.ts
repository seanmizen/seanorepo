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
  BUCKET_MS,
  createReadingStore,
  KEEP_MS,
  RAW_KEEP_MS,
} from './readings';
import { createScoreStore } from './scores';

const MIN = 60_000;
const DAY = 24 * 60 * MIN;
const T0 = Date.UTC(2026, 11, 1, 12, 0, 0);

const setup = (opts: { mock?: boolean; now?: () => number } = {}) => {
  const db = openDatabase(':memory:');
  const readings = createReadingStore(db);
  const devices = createDeviceStore(db);
  const mock = opts.mock ? createReadingStore(openDatabase(':memory:')) : null;
  const now = opts.now ?? (() => T0);
  const scores = createScoreStore(db);
  const app = buildApp({
    config,
    readings,
    devices,
    scores,
    mock,
    devAdmin: true,
    now,
  });
  return { app, readings, devices, scores, mock };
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
      scores: createScoreStore(db),
      devices,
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
      scores: createScoreStore(db),
      devices: createDeviceStore(db),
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
      scores: createScoreStore(db),
      devices: createDeviceStore(db),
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
      scores: createScoreStore(db),
      devices: createDeviceStore(db),
    });
    for (const url of [
      '/api/house/admin/readings?room=lounge',
      '/api/house/admin/rooms',
    ]) {
      expect((await app.inject({ url })).statusCode).toBe(503);
    }
  });
});

describe('the score board (REQ-HOUSE-023)', () => {
  const post = (
    app: ReturnType<typeof setup>['app'],
    token: string | null,
    payload: Record<string, unknown>,
  ) =>
    app.inject({
      method: 'POST',
      url: '/api/house/scores',
      headers: token ? auth(token) : {},
      payload,
    });

  test('a kiosk posts, the board keeps the best of each device', async () => {
    const { app } = setup();
    const hall = await pair(app, { role: 'kiosk', name: 'Hall tablet' });
    const flat = await pair(app, { role: 'kiosk', name: 'Flat 3' });
    expect(
      (await post(app, hall.token, { game: 'snake', score: 12 })).statusCode,
    ).toBe(201);
    const lower = await post(app, hall.token, { game: 'snake', score: 5 });
    expect(lower.statusCode).toBe(201);
    expect(lower.json().best).toBe(12);
    await post(app, flat.token, { game: 'snake', score: 30 });

    // No token needed to read it.
    const res = await app.inject({ url: '/api/house/scores?game=snake' });
    expect(res.statusCode).toBe(200);
    expect(res.json().scores).toEqual([
      { name: 'Flat 3', score: 30 },
      { name: 'Hall tablet', score: 12 },
    ]);
  });

  test('the board shows the top 10 only', async () => {
    // The store directly: pairing allows 10 codes in each minute.
    const { app, scores } = setup();
    for (let i = 0; i < 12; i++) {
      scores.add(
        { house: 'home', game: 'snake', deviceId: i + 1, name: `Tablet ${i}` },
        i,
        T0,
      );
    }
    const res = await app.inject({ url: '/api/house/scores?game=snake' });
    const board = res.json().scores as { score: number }[];
    expect(board).toHaveLength(10);
    expect(board[0].score).toBe(11);
    expect(board[9].score).toBe(2);
  });

  test('a post needs a kiosk token', async () => {
    const { app } = setup();
    expect(
      (await post(app, null, { game: 'snake', score: 3 })).statusCode,
    ).toBe(401);
    const sensor = await pair(app, {
      role: 'sensor',
      name: 'Lounge sensor',
      room: 'lounge',
    });
    expect(
      (await post(app, sensor.token, { game: 'snake', score: 3 })).statusCode,
    ).toBe(403);
  });

  test('a score over the limit, or a bad game, gets 400', async () => {
    const { app } = setup();
    const k = await pair(app, { role: 'kiosk', name: 'Hall tablet' });
    for (const body of [
      { game: 'snake', score: 1001 },
      { game: 'snake', score: -1 },
      { game: 'snake', score: 2.5 },
      { game: 'snake', score: '7' },
      { game: 'chess', score: 3 },
      {},
    ]) {
      expect((await post(app, k.token, body)).statusCode).toBe(400);
    }
    expect(
      (await app.inject({ url: '/api/house/scores?game=chess' })).statusCode,
    ).toBe(400);
    expect((await app.inject({ url: '/api/house/scores' })).statusCode).toBe(
      400,
    );
    const res = await app.inject({ url: '/api/house/scores?game=snake' });
    expect(res.json().scores).toEqual([]);
  });
});
