import { describe, expect, test } from 'bun:test';
import Stripe from 'stripe';
import { createBilling } from './billing';
import { readConfig } from './config';
import { WELCOME_TOKENS } from './ideas';
import { makeBackend, signIn } from './test-helpers';

const json = (response: { body: string }) => JSON.parse(response.body);

describe('sign-in', () => {
  test('the link from the mail signs the user in one time only', async () => {
    const mails: { to: string; link: string }[] = [];
    const b = makeBackend({ mails });
    const asked = await b.app.inject({
      method: 'POST',
      url: '/api/auth/request',
      payload: { email: ' Parent@Example.com ' },
    });
    expect(json(asked)).toEqual({ sent: true });
    expect(mails).toHaveLength(1);
    expect(mails[0].to).toBe('parent@example.com');
    const token = mails[0].link.split('#verify=')[1];

    const first = await b.app.inject({
      method: 'POST',
      url: '/api/auth/verify',
      payload: { token },
    });
    expect(first.statusCode).toBe(200);
    const cookie = first.cookies[0];
    expect(cookie).toMatchObject({
      name: 'bedtime_session',
      httpOnly: true,
      sameSite: 'Lax',
    });

    const me = await b.app.inject({
      url: '/api/auth/me',
      headers: { cookie: `${cookie.name}=${cookie.value}` },
    });
    expect(json(me)).toEqual({
      user: { email: 'parent@example.com' },
      tokens: WELCOME_TOKENS,
    });

    const second = await b.app.inject({
      method: 'POST',
      url: '/api/auth/verify',
      payload: { token },
    });
    expect(second.statusCode).toBe(400);
  });

  test('signed out is an answer, and sign-out revokes the session', async () => {
    const b = makeBackend();
    expect(json(await b.app.inject({ url: '/api/auth/me' }))).toEqual({
      user: null,
      tokens: 0,
    });
    const cookie = await signIn(b);
    await b.app.inject({
      method: 'POST',
      url: '/api/auth/logout',
      headers: { cookie },
    });
    // The old cookie value does not work after sign-out.
    expect(
      json(await b.app.inject({ url: '/api/auth/me', headers: { cookie } }))
        .user,
    ).toBeNull();
  });

  test('development with no SMTP shows the link, and production does not', async () => {
    const dev = makeBackend();
    const shown = json(
      await dev.app.inject({
        method: 'POST',
        url: '/api/auth/request',
        payload: { email: 'a@b.co' },
      }),
    );
    expect(shown.devLink).toStartWith('http://localhost:4150/#verify=');

    const prod = makeBackend({
      env: {
        NODE_ENV: 'production',
        SESSION_SECRET: 'x'.repeat(40),
        SMTP_HOST: 'h',
        SMTP_USER: 'u',
        SMTP_PASS: 'p',
      },
    });
    const refused = await prod.app.inject({
      method: 'POST',
      url: '/api/auth/request',
      payload: { email: 'a@b.co' },
    });
    expect(refused.statusCode).toBe(503);
    expect(refused.body).not.toContain('verify=');
  });

  test('the sixth link for one address in 15 minutes gets 429', async () => {
    const b = makeBackend();
    const ask = () =>
      b.app.inject({
        method: 'POST',
        url: '/api/auth/request',
        payload: { email: 'a@b.co' },
      });
    for (let i = 0; i < 5; i++) expect((await ask()).statusCode).toBe(200);
    expect((await ask()).statusCode).toBe(429);
  });

  test('production with no secrets answers 503, and the health check answers', async () => {
    const b = makeBackend({ env: { NODE_ENV: 'production' } });
    expect((await b.app.inject({ url: '/api/config' })).statusCode).toBe(503);
    expect(json(await b.app.inject({ url: '/api/health' }))).toEqual({
      ok: true,
      configured: false,
    });
  });
});

test('production with payments and no image provider answers 503', async () => {
  const b = makeBackend({
    env: {
      NODE_ENV: 'production',
      SESSION_SECRET: 'x'.repeat(40),
      SMTP_HOST: 'h',
      SMTP_USER: 'u',
      SMTP_PASS: 'p',
      STRIPE_SECRET_KEY: 'sk_live_x',
    },
  });
  expect((await b.app.inject({ url: '/api/config' })).statusCode).toBe(503);
});

describe('tokens', () => {
  const stripe = new Stripe('sk_test_none');
  const secret = 'whsec_test';
  const billingFor = () => {
    const config = readConfig({
      STRIPE_SECRET_KEY: 'sk_test_none',
      STRIPE_WEBHOOK_SECRET: secret,
    });
    return createBilling(config, stripe);
  };
  const event = (userId: number, paymentStatus = 'paid', id = 'cs_test_1') =>
    JSON.stringify({
      id: 'evt_1',
      object: 'event',
      type: 'checkout.session.completed',
      data: {
        object: {
          id,
          object: 'checkout.session',
          payment_status: paymentStatus,
          metadata: { userId: String(userId), packId: 'small' },
        },
      },
    });
  const post = async (
    b: ReturnType<typeof makeBackend>,
    payload: string,
    signWith = secret,
  ) =>
    b.app.inject({
      method: 'POST',
      url: '/api/billing/webhook',
      payload,
      headers: {
        'content-type': 'application/json',
        'stripe-signature': await stripe.webhooks.generateTestHeaderStringAsync(
          {
            payload,
            secret: signWith,
          },
        ),
      },
    });

  test('a paid checkout adds the tokens of the pack, one time only', async () => {
    const b = makeBackend({ billing: billingFor() });
    const { user } = b.store.findOrCreateUser('parent@example.com');
    expect((await post(b, event(user.id))).statusCode).toBe(200);
    expect(b.store.balance(user.id)).toBe(100);
    // Stripe sends the same event again.
    expect((await post(b, event(user.id))).statusCode).toBe(200);
    expect(b.store.balance(user.id)).toBe(100);
  });

  test('a wrong signature adds nothing', async () => {
    const b = makeBackend({ billing: billingFor() });
    const { user } = b.store.findOrCreateUser('parent@example.com');
    expect((await post(b, event(user.id), 'whsec_other')).statusCode).toBe(400);
    expect(b.store.balance(user.id)).toBe(0);
  });

  test('a checkout that is not paid yet adds nothing', async () => {
    const b = makeBackend({ billing: billingFor() });
    const { user } = b.store.findOrCreateUser('parent@example.com');
    await post(b, event(user.id, 'unpaid'));
    expect(b.store.balance(user.id)).toBe(0);
  });

  test('checkout: Stripe gives the URL. With no Stripe, development gives free tokens', async () => {
    const withStripe = makeBackend({
      billing: {
        ...billingFor(),
        createCheckout: async (_user, pack) => `https://pay.example/${pack.id}`,
      },
    });
    const cookie = await signIn(withStripe);
    const paid = await withStripe.app.inject({
      method: 'POST',
      url: '/api/billing/checkout',
      headers: { cookie },
      payload: { packId: 'medium' },
    });
    expect(json(paid)).toEqual({ url: 'https://pay.example/medium' });

    const dev = makeBackend();
    const devCookie = await signIn(dev);
    const free = await dev.app.inject({
      method: 'POST',
      url: '/api/billing/checkout',
      headers: { cookie: devCookie },
      payload: { packId: 'small' },
    });
    expect(json(free)).toEqual({ url: null, tokens: WELCOME_TOKENS + 100 });

    const anonymous = await dev.app.inject({
      method: 'POST',
      url: '/api/billing/checkout',
      payload: { packId: 'small' },
    });
    expect(anonymous.statusCode).toBe(401);
  });
});

describe('stories', () => {
  test('a story from start to picture, through the HTTP API', async () => {
    const b = makeBackend();
    const cookie = await signIn(b);
    const created = await b.app.inject({
      method: 'POST',
      url: '/api/stories',
      headers: { cookie },
      payload: { settings: { listen: 'typed', style: 'crayon' } },
    });
    expect(created.statusCode).toBe(201);
    const story = json(created);
    expect(story.settings).toMatchObject({
      cadenceSec: 10,
      style: 'crayon',
      listen: 'typed',
      image: 'mock',
    });

    const said = await b.app.inject({
      method: 'POST',
      url: `/api/stories/${story.id}/say`,
      headers: { cookie },
      payload: { text: "Let's design Mr Bear, a big brown bear" },
    });
    expect(json(said)).toEqual({
      line: {
        id: expect.any(Number),
        text: "Let's design Mr Bear, a big brown bear",
      },
    });
    await b.engine.flush(story.id);

    const state = json(
      await b.app.inject({
        url: `/api/stories/${story.id}`,
        headers: { cookie },
      }),
    );
    expect(state.title).toBe('Meet Mr Bear');
    expect(state.characters).toHaveLength(1);
    expect(state.scenes).toHaveLength(1);

    // The picture needs no session: the id is the permission.
    const picture = await b.app.inject({ url: state.scenes[0].image });
    expect(picture.statusCode).toBe(200);
    expect(picture.headers['content-type']).toBe('image/svg+xml');
    expect(picture.headers['content-security-policy']).toContain(
      "default-src 'none'",
    );

    const list = json(
      await b.app.inject({ url: '/api/stories', headers: { cookie } }),
    );
    expect(list.stories).toMatchObject([
      { id: story.id, title: 'Meet Mr Bear', scenes: 1 },
    ]);
  });

  test('a story keeps all its words in order, with or without a picture', async () => {
    const b = makeBackend();
    const cookie = await signIn(b);
    const make = async () =>
      json(
        await b.app.inject({
          method: 'POST',
          url: '/api/stories',
          headers: { cookie },
          payload: { settings: { listen: 'typed' } },
        }),
      );
    const [one, two] = [await make(), await make()];
    expect(one.lines).toEqual([]);
    const events: unknown[] = [];
    b.engine.subscribe(one.id, (event) => events.push(event));
    const said = Array.from(
      { length: 30 },
      (_, i) => `Part ${i} of the story.`,
    );
    for (const text of ['  hm \n ', ...said]) {
      const sent = await b.app.inject({
        method: 'POST',
        url: `/api/stories/${one.id}/say`,
        headers: { cookie },
        payload: { text },
      });
      expect(events).toContainEqual({ type: 'heard', line: json(sent).line });
    }
    await b.app.inject({
      method: 'POST',
      url: `/api/stories/${two.id}/say`,
      headers: { cookie },
      payload: { text: 'Another story.' },
    });
    const read = async (id: string) =>
      json(
        await b.app.inject({ url: `/api/stories/${id}`, headers: { cookie } }),
      ).lines.map((l: { text: string }) => l.text);
    expect(await read(one.id)).toEqual(['hm', ...said]);
    expect(await read(two.id)).toEqual(['Another story.']);
    await b.engine.flush(one.id);
    await b.engine.flush(two.id);
  });

  test('a story of another user answers 404', async () => {
    const b = makeBackend();
    const owner = await signIn(b, 'owner@example.com');
    const other = await signIn(b, 'other@example.com');
    const story = json(
      await b.app.inject({
        method: 'POST',
        url: '/api/stories',
        headers: { cookie: owner },
      }),
    );
    for (const request of [
      { url: `/api/stories/${story.id}` },
      { url: `/api/stories/${story.id}/events` },
      {
        method: 'POST' as const,
        url: `/api/stories/${story.id}/say`,
        payload: { text: 'hello there' },
      },
      {
        method: 'POST' as const,
        url: `/api/stories/${story.id}/settings`,
        payload: { sound: true },
      },
    ]) {
      expect(
        (await b.app.inject({ ...request, headers: { cookie: other } }))
          .statusCode,
      ).toBe(404);
      expect((await b.app.inject(request)).statusCode).toBe(401);
    }
  });

  test('settings change during a story', async () => {
    const b = makeBackend();
    const cookie = await signIn(b);
    const story = json(
      await b.app.inject({
        method: 'POST',
        url: '/api/stories',
        headers: { cookie },
      }),
    );
    const changed = await b.app.inject({
      method: 'POST',
      url: `/api/stories/${story.id}/settings`,
      headers: { cookie },
      payload: { captions: false, cadenceSec: 20 },
    });
    expect(json(changed).settings).toMatchObject({
      captions: false,
      cadenceSec: 20,
    });
    expect(b.store.story(story.id)?.settings.cadenceSec).toBe(20);
  });

  test('a recording becomes words, and the recording does not stay', async () => {
    const b = makeBackend();
    const cookie = await signIn(b);
    const seen: string[] = [];
    b.registry.transcribers.set('fake', {
      id: 'fake',
      label: 'Fake',
      transcribe: async (audio, url) => {
        seen.push(url, audio.contentType);
        return 'Mr Bear set off.';
      },
    });
    const story = json(
      await b.app.inject({
        method: 'POST',
        url: '/api/stories',
        headers: { cookie },
        payload: { settings: { listen: 'fake' } },
      }),
    );
    expect(story.settings.listen).toBe('fake');
    const sent = await b.app.inject({
      method: 'POST',
      url: `/api/stories/${story.id}/listen`,
      headers: { cookie, 'content-type': 'audio/mp4;codecs=mp4a' },
      payload: Buffer.from([1, 2, 3]),
    });
    expect(json(sent).line.text).toBe('Mr Bear set off.');
    expect(seen[1]).toBe('audio/mp4');
    const path = seen[0].replace('http://localhost:4150', '');
    expect((await b.app.inject({ url: path })).statusCode).toBe(404);
    await b.engine.flush(story.id);
    expect(b.store.scenes(story.id)).toHaveLength(1);
  });

  test('a story with typed words refuses a recording', async () => {
    const b = makeBackend();
    const cookie = await signIn(b);
    const story = json(
      await b.app.inject({
        method: 'POST',
        url: '/api/stories',
        headers: { cookie },
      }),
    );
    const sent = await b.app.inject({
      method: 'POST',
      url: `/api/stories/${story.id}/listen`,
      headers: { cookie, 'content-type': 'audio/mp4' },
      payload: Buffer.from([1]),
    });
    expect(sent.statusCode).toBe(409);
  });

  test('an address that is not on the list gets no link, and the answer is the same', async () => {
    const mails: { to: string; link: string }[] = [];
    const b = makeBackend({
      env: { ALLOWED_EMAILS: 'Sean@Example.com' },
      mails,
    });
    const ask = (email: string) =>
      b.app.inject({
        method: 'POST',
        url: '/api/auth/request',
        payload: { email },
      });
    expect(json(await ask('other@example.com'))).toEqual({ sent: true });
    expect(json(await ask('sean@example.com'))).toEqual({ sent: true });
    expect(mails.map((m) => m.to)).toEqual(['sean@example.com']);
  });

  test('an unknown media id answers 404', async () => {
    const b = makeBackend();
    expect(
      (await b.app.inject({ url: '/api/media/../../etc/passwd' })).statusCode,
    ).toBe(404);
    expect(
      (await b.app.inject({ url: `/api/media/${'a'.repeat(64)}` })).statusCode,
    ).toBe(404);
  });
});
