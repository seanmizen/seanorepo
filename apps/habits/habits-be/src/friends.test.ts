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
