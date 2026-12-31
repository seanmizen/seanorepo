/**
 * friends.mjs: friends in a real browser, with the real backend
 * (REQ-HABITS-033, REQ-HABITS-034, REQ-HABITS-035).
 *
 * Run it: yarn workspace habits test:friends. It builds the page first.
 */

import { run, sleep } from './app.mjs';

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

  // Who can find me (REQ-HABITS-034, REQ-HABITS-035).
  await bob.api('PUT', '/users/ann/follow');
  const cat = await person('cat', 'Cat');
  await ann.open('/users/ann?find');
  await ann.p.evaluate(() =>
    [...document.querySelectorAll('.pick')]
      .find((b) => b.innerText.startsWith('Private profile'))
      .click(),
  );
  await sleep(400);
  check(
    'the choice is saved',
    (await ann.api('GET', '/settings')).findBy === 'private',
  );
  await shot(ann.p, 'setting');
  await ann.open('/users');
  await ann.tap('Invite a friend');
  check(
    'the invite of a private user says who can use it',
    (await ann.text()).includes(
      'This link only works for people who already follow you.',
    ),
  );
  await shot(ann.p, 'invite');
  await ann.tap('Change who can find me');
  check('it opens the setting', ann.p.url().endsWith('/users/ann?find'));

  const seen = async (path) => {
    await cat.open(path);
    return (await cat.text()).replace(/\s+/g, ' ');
  };
  const hidden = await seen('/users/ann?add');
  check(
    'a stranger sees that the profile is not available',
    hidden.includes('It might have been deleted or made private'),
  );
  check(
    'the text is the same for an unknown username',
    hidden === (await seen('/users/nobody?add')),
  );
  await shot(cat.p, 'missing');
  await bob.open('/users/ann');
  check('a follower still sees the page', (await bob.text()).includes('@ann'));
});
