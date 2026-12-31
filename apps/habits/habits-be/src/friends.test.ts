import { expect, test } from 'bun:test';
import { setup } from './test-app';

test('a user removes a follower, and hears about a new follow (REQ-HABITS-033)', async () => {
  const { user, accounts, mailer } = await setup();
  const ann = user('ann');
  const bob = user('bob');
  await bob.call('PUT', '/users/ann/follow');
  await ann.call('PUT', '/users/bob/follow');
  expect(accounts.unread(ann.id)).toBe(1);
  expect((await ann.call('DELETE', '/followers/bob')).status).toBe(200);

  const feed = async (who: typeof ann) =>
    (await who.call('GET', '/feed')).json.people.map(
      (p: { user: { username: string } }) => p.user.username,
    );
  expect(await feed(bob)).toEqual(['bob']);
  // Ann still follows Bob, and Bob gets no message.
  expect(await feed(ann)).toEqual(['ann', 'bob']);
  expect(accounts.unread(bob.id)).toBe(1);
  expect(mailer.outbox).toHaveLength(0);
  expect((await bob.call('POST', '/users/ann/bother')).json.result).toBe(
    'not-friends',
  );
  expect((await ann.call('DELETE', '/followers/bob')).status).toBe(404);
  expect((await ann.call('DELETE', '/followers/nobody')).status).toBe(404);

  accounts.markRead(ann.id);
  await bob.call('PUT', '/users/ann/follow');
  expect(accounts.unread(ann.id)).toBe(1);
});

test('each choice of "Who can find me", on each route (REQ-HABITS-034)', async () => {
  const { user, app } = await setup();
  const ann = user('ann');
  const fan = user('fan');
  const bob = user('bob');
  await fan.call('PUT', '/users/ann/follow');
  // Ann shares a habit with each user.
  const spec = {
    fields: [{ id: 'a', label: 'Done', kind: 'check', extra: false }],
    need: 'all',
    rest: false,
  };
  await ann.call('POST', '/mine', {
    name: 'Zither',
    spec,
    role: 'needed',
    private: false,
    share: true,
  });
  const card = () => app.inject({ url: '/api/habits/card/ann' });
  const zither = async () =>
    (await bob.call('GET', '/shared')).json.habits.find(
      (h: { name: string }) => h.name === 'Zither',
    );
  const choose = (findBy: string) => ann.call('PUT', '/settings', { findBy });

  expect((await zither()).owner).toBe('ann');
  expect((await choose('nobody')).status).toBe(400);
  expect((await choose('username')).json.findBy).toBe('username');
  expect((await bob.call('GET', '/users/ann')).status).toBe(200);
  expect((await card()).statusCode).toBe(200);
  expect(await zither()).toMatchObject({ owner: null, ours: false });
  expect((await bob.call('GET', '/shared?q=ann')).json.habits).toEqual([]);

  await choose('private');
  // The same answer as for a username that nobody has.
  for (const [method, path] of [
    ['GET', ''],
    ['PUT', '/follow'],
    ['DELETE', '/follow'],
    ['POST', '/bother'],
  ] as const) {
    const hidden = await bob.call(method, `/users/ann${path}`);
    expect(hidden.status).toBe(404);
    expect(hidden).toEqual(await bob.call(method, `/users/nobody${path}`));
  }
  const hidden = await card();
  const nobody = await app.inject({ url: '/api/habits/card/nobody' });
  expect([hidden.statusCode, hidden.body]).toEqual([404, nobody.body]);
  expect((await zither()).owner).toBeNull();

  // A follower and Ann still see the page.
  const page = await fan.call('GET', '/users/ann');
  expect(page.json).toMatchObject({ isPrivate: true, youFollow: true });
  expect((await ann.call('GET', '/users/ann')).status).toBe(200);
  expect((await fan.call('GET', '/feed')).json.people).toHaveLength(2);
  // Not after the end of the follow.
  await fan.call('DELETE', '/users/ann/follow');
  expect((await fan.call('GET', '/users/ann')).status).toBe(404);
  expect((await fan.call('PUT', '/users/ann/follow')).status).toBe(404);

  // Bob sees the name of a private follower, and cannot open the page.
  await ann.call('PUT', '/users/bob/follow');
  const [follower] = (await bob.call('GET', '/users')).json.followers;
  expect(follower).toMatchObject({ username: 'ann', open: false });
  const [item] = (await bob.call('GET', '/notifications')).json.notifications;
  expect(item.actor).toMatchObject({ username: 'ann', open: false });
});

test('a user from before the search gets the note one time', async () => {
  const { user, db } = await setup();
  const ann = user('ann');
  const me = async () => (await ann.call('GET', '/me')).json.user;
  expect(await me()).toMatchObject({ findBy: 'everyone', findNote: false });
  db.run('UPDATE users SET find_note = 1');
  expect((await me()).findNote).toBe(true);
  await ann.call('PUT', '/settings', { findNote: false });
  expect(await me()).toMatchObject({ findBy: 'everyone', findNote: false });
});

test('the search finds names and usernames together (REQ-HABITS-036)', async () => {
  const { user, accounts } = await setup();
  const ann = user('ann');
  const people = [
    ['okafor_s', 'Sam Okafor'],
    ['samira', 'Samira Khan'],
    ['samwise99', 'Dan Price'],
    ['jose', 'José Núñez'],
    ['hidden_sam', 'Sam Hidden'],
    ['secret_sam', 'Sam Secret'],
  ].map(([username, name]) => {
    const u = user(username);
    accounts.setProfile(u.id, username, name);
    return u;
  });
  const [, samira, , , hidden, secret] = people;
  await hidden.call('PUT', '/settings', { findBy: 'username' });
  await secret.call('PUT', '/settings', { findBy: 'private' });
  const find = async (q: string, who = ann) =>
    (await who.call('GET', `/find?q=${encodeURIComponent(q)}`)).json.people.map(
      (p: { username: string }) => p.username,
    );

  expect(await find('sam')).toEqual(['okafor_s', 'samira', 'samwise99']);
  expect(await find('SAM O')).toEqual(['okafor_s']);
  expect(await find('@samira')).toEqual(['samira']);
  expect(await find('nunez')).toEqual(['jose']);
  expect(await find('khan')).toEqual(['samira']);
  for (const none of ['', 'sa', '%%%', '___', 'ann', 'example.com'])
    expect(await find(none)).toEqual([]);

  // Only the exact username finds this one, and nothing finds a private one.
  expect(await find('hidden_sa')).toEqual([]);
  expect(await find('hidden_sam')).toEqual(['hidden_sam']);
  expect(await find('secret_sam')).toEqual([]);

  await ann.call('PUT', '/users/samira/follow');
  await samira.call('PUT', '/users/ann/follow');
  const { people: found } = (await ann.call('GET', '/find?q=samira')).json;
  // No email, and nothing about the setting.
  expect(found).toEqual([
    {
      username: 'samira',
      name: 'Samira Khan',
      youFollow: true,
      followsYou: true,
    },
  ]);
  await samira.call('PUT', '/settings', { findBy: 'private' });
  expect(await find('samira')).toEqual(['samira']);
  expect(await find('samira', hidden)).toEqual([]);
});

test('a user cannot search without end', async () => {
  const { user } = await setup();
  const ann = user('ann');
  for (let i = 0; i < 60; i++) await ann.call('GET', '/find?q=sam');
  expect((await ann.call('GET', '/find?q=sam')).status).toBe(429);
  expect((await user('bob').call('GET', '/find?q=sam')).status).toBe(200);
});

test('the page of a user has the state of each habit, and no private one (REQ-HABITS-039)', async () => {
  const { user, db } = await setup();
  const ann = user('ann');
  const bob = user('bob');
  const add = async (name: string) => {
    await ann.call('POST', '/mine', {
      name,
      spec: {
        fields: [{ id: 'a', label: 'Done', kind: 'check', extra: false }],
        need: 'all',
        rest: true,
      },
      role: 'needed',
      private: false,
      share: false,
    });
    return (await ann.call('GET', '/mine')).json.habits.find(
      (h: { name: string }) => h.name === name,
    ).slug;
  };
  const gym = await add('Gym');
  const secret = await add('Secret');
  const today = new Date().toISOString().slice(0, 10);
  for (const slug of [gym, secret]) {
    const saved = await ann.call('PUT', `/log/${today}/${slug}`, {
      rest: false,
      values: { a: true },
    });
    expect(saved.status).toBe(200);
  }
  db.query('UPDATE user_habits SET private = 1 WHERE slug = ?').run(secret);
  const page = (await bob.call('GET', `/users/ann?from=${today}&to=${today}`))
    .json;
  expect(page.habits).toHaveLength(1);
  expect(page.habits[0]).toMatchObject({
    name: 'Gym',
    states: { [today]: 'done' },
  });
  expect(JSON.stringify(page)).not.toContain('Secret');
});
