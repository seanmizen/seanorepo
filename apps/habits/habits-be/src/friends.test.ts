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
