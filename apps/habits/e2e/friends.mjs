/**
 * friends.mjs: friends in a real browser, with the real backend
 * (REQ-HABITS-033, REQ-HABITS-034, REQ-HABITS-035,
 * REQ-HABITS-036).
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

  // The search for friends (REQ-HABITS-036).
  await person('samira', 'Samira Khan');
  await person('okafor_s', 'Sam Okafor');
  await cat.open('/feed');
  await shot(cat.p, 'feed');
  await cat.tap('Add friend');
  check('"Add friend" opens the search', cat.p.url().endsWith('/users?q='));
  const field = '.search input';
  check(
    'it is ready to type',
    await cat.p.$eval(field, (e) => e === document.activeElement),
  );
  await cat.p.keyboard.type('sa');
  await sleep(500);
  check(
    '2 letters ask for more',
    (await cat.text()).includes('Type 3 letters'),
  );
  await cat.p.keyboard.type('m');
  await sleep(700);
  const names = () =>
    cat.p.$$eval('.person b', (all) => all.map((e) => e.innerText).join());
  check(
    'it finds a name and a username',
    (await names()) === 'Sam Okafor,Samira Khan',
    await names(),
  );
  check('the search has an address', cat.p.url().endsWith('/users?q=sam'));
  await shot(cat.p, 'search');
  await cat.tap('Add: Samira Khan');
  check('Add follows', (await cat.text()).includes('Following'));
  check(
    'the server has the follow',
    (await cat.api('GET', '/users')).following[0]?.username === 'samira',
  );
  await cat.p.reload();
  await sleep(700);
  check('a reload keeps the search', (await names()).includes('Sam Okafor'));
  await cat.open('/users?q=priya');
  check(
    'no result offers the invite',
    (await cat.text()).includes('No one found for “priya”') &&
      (await cat.text()).includes('Invite a friend'),
  );
  await cat.open('/users?q=ann');
  check('a private profile is not in the search', (await names()) === '');
  await ann.open('/users');
  await shot(ann.p, 'friends');
});
