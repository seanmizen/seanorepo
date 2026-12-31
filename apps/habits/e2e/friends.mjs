/**
 * friends.mjs: friends in a real browser, with the real backend
 * (REQ-HABITS-033).
 *
 * Run it: yarn workspace habits test:friends. It builds the page first.
 */

import { run } from './app.mjs';

await run({ name: 'friends', port: 4187 }, async ({ person, check, shot }) => {
  const ann = await person('ann', 'Ann');
  const bob = await person('bob', 'Bob');
  await bob.api('PUT', '/users/ann/follow');

  await ann.open('/users');
  await ann.tap('Remove Bob');
  check(
    'the question says what happens',
    (await ann.text()).includes('You’ll disappear from Bob’s feed'),
  );
  await shot(ann.p, 'remove');
  await ann.tap('Cancel');
  check(
    'Cancel keeps the follower',
    (await ann.api('GET', '/users')).followers.length === 1,
  );
  await ann.tap('Remove Bob');
  await ann.tap('Remove follower');
  check(
    'it says that the follower is gone',
    (await ann.text()).includes('Bob doesn’t follow you any more.'),
  );
  check(
    'the list has no follower',
    (await ann.text()).includes('No one follows you yet.'),
  );
  check(
    'the feed of the removed person has only that person',
    (await bob.api('GET', '/feed')).people.length === 1,
  );
});
