/**
 * unsaved.mjs: a form asks before it drops changes, in a real browser with
 * the real backend (REQ-HABITS-038).
 *
 * Run it: yarn workspace habits test:unsaved. It builds the page first.
 */

import { run, sleep } from './app.mjs';

await run({ name: 'unsaved', port: 4190 }, async ({ person, check, shot }) => {
  const { p, api, open, text, tap } = await person('ann', 'Ann');
  await api('POST', '/mine', {
    name: 'Stretch',
    spec: {
      fields: [{ id: 'a', label: 'Done', kind: 'check', extra: false }],
      need: 'all',
      rest: false,
    },
    role: 'needed',
    private: false,
    share: false,
  });
  const { habits } = await api('GET', '/mine');
  const { slug, name } = habits[0];
  const form = `/log/edit/${slug}`;
  const NAME = '[aria-label="Name of the habit"]';
  const type = async (more) => {
    await p.focus(NAME);
    await p.keyboard.press('End');
    await p.keyboard.type(more);
    await sleep(100);
  };
  const saved = async () =>
    (await api('GET', '/mine')).habits.find((h) => h.slug === slug).name;
  const asks = async () => (await text()).includes('Save your changes?');
  const at = () => new URL(p.url()).pathname;
  const back = async () => {
    await p.evaluate(() => window.history.back());
    await sleep(600);
  };
  /** From the list to the form, as a user does it. */
  const enter = async () => {
    await open('/log');
    await p.evaluate(() => {
      document.querySelector('a[href="/log/edit"]').click();
    });
    await sleep(300);
    await p.evaluate((href) => {
      document.querySelector(`a[href="${href}"]`).click();
    }, form);
    await sleep(300);
  };

  await enter();
  const onScreen = await p.$eval('.save-bar .btn', (b) => {
    const r = b.getBoundingClientRect();
    return (
      window.scrollY === 0 &&
      r.bottom <= document.querySelector('.tabs').getBoundingClientRect().top
    );
  });
  check('Save is on the screen with no scroll', onScreen);
  await back();
  check('with no changes, Back asks nothing', at() === '/log/edit');

  await enter();
  await type(' one');
  await shot(p, 'form');
  await back();
  check('Back asks', (await asks()) && at() === form);
  await shot(p, 'ask');
  await tap('Stay on this page');
  check(
    'the changes are still there',
    (await p.$eval(NAME, (e) => e.value)) === `${name} one`,
  );
  await back();
  check('Back asks a second time', (await asks()) && at() === form);
  await tap('Discard changes');
  await sleep(600);
  check('Discard goes to the list', at() === '/log/edit', at());
  check('and saves nothing', (await saved()) === name);

  await enter();
  await type(' two');
  await back();
  await tap('Save', '.sheet');
  await sleep(1200);
  check('Save in the question saves', (await saved()) === `${name} two`);
  check('and goes on', at() === '/log/edit', at());

  await enter();
  await type('x');
  await p.keyboard.press('Backspace');
  await sleep(100);
  await back();
  await sleep(300);
  check('a change that the user took back asks nothing', at() === '/log/edit');

  await enter();
  await type(' three');
  await tap('Feed');
  check('a tab asks', (await asks()) && at() === form);
  await tap('Discard changes');
  check('and goes to the tab', at() === '/feed', at());
  await back();
  check('no extra step stays in the history', at() !== '/feed');

  // The app opens on the form, so there is no page before it.
  await open('/calendar');
  await p.goto(`about:blank`);
  const q = await p.browserContext().newPage();
  await q.goto(new URL(form, 'http://localhost:4190').href);
  await q.waitForSelector(NAME);
  await q.type(NAME, 'zz');
  let reload = '';
  q.on('dialog', (d) => {
    reload = d.type();
    return d.dismiss();
  });
  await q.reload({ timeout: 1500 }).catch(() => undefined);
  check('a reload asks', reload === 'beforeunload', reload);
  await q.close({ runBeforeUnload: false });

  // A new habit, with an option that has no "Add" yet.
  await open('/log/new');
  await p.focus(NAME);
  await p.keyboard.type('Sauna');
  await p.evaluate(() =>
    [...document.querySelectorAll('.pick')]
      .find((b) => b.innerText.startsWith('Pick from a list'))
      .click(),
  );
  await p.focus('[aria-label="New option"]');
  await p.keyboard.type('Hot, Cold');
  await tap('Log', '.tabs');
  check('a new habit asks', (await text()).includes('Add this habit?'));
  await tap('Add to my log', '.sheet');
  await sleep(1200);
  const made = (await api('GET', '/mine')).habits.find(
    (h) => h.name === 'Sauna',
  );
  check(
    'it adds the habit, with the half-typed options',
    made?.spec.fields[0].options.join() === 'Hot,Cold',
    JSON.stringify(made),
  );
  check('and goes to the log', at() === '/log', at());
});
