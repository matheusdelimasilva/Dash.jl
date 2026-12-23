// Components inside the props of a third-party package. Runs against test/component_props/app.jl
// (default http://127.0.0.1:8053, override with DASHAPP_URL).
import { chromium } from 'playwright';
import assert from 'node:assert/strict';

const baseURL = process.env.DASHAPP_URL || 'http://127.0.0.1:8053';
const browser = await chromium.launch();
try {
  const page = await browser.newPage({baseURL});
  page.setDefaultTimeout(12000);
  const errors = [];
  page.on('pageerror', e => errors.push(e.message));
  page.on('console', m => { if (m.type() === 'error') errors.push(m.text()); });
  page.on('response', r => { if (r.status() >= 400) errors.push(r.status() + ' ' + r.url()); });
  await page.goto('/');
  const click = id => page.locator('#' + id).click();
  const shows = (selector, text) => page.waitForFunction(([s, t]) =>
    [...document.querySelectorAll(s)].map(e => e.textContent).join('|') === t, [selector, text])
    .catch(async () => assert.equal((await page.locator(selector).allTextContents()).join('|'), text, errors.join('\n')));

  await shows('#panel-icon', 'first-icon');
  await shows('#panel-loader', 'loading');
  await shows('#panel-slots li', 'left slot|right slot');
  await shows('#panel-options li', 'plain|strings');
  await shows('#panel-items li', 'one|two');

  await click('first-icon');
  await shows('#log', 'first 1');
  await click('update');
  await shows('#first-icon', 'updated');

  await click('replace');
  await shows('#panel-icon', 'second-icon');
  await click('second-icon');
  await shows('#log', 'second 1');
  await click('remove');
  await shows('#panel-icon', '(none)');
  await click('replace');
  await shows('#panel-icon', 'second-icon');

  // The renderer inspects only the first item of an array, so it must not decide for the rest.
  for (const [state, text] of [['omitted', '(none)|component'], ['text', 'one|two'],
    ['nothing', '(none)|component'], ['zero', '0|component'], ['text', 'one|two']]) {
    await click('items-' + state);
    await shows('#panel-items li', text);
  }
  assert.deepEqual(errors, []);
  console.log('Passed components in third-party props: render, callbacks, replacement, removal and arrays.');
} finally {
  await browser.close();
}
