// Run against examples/parity/parity.jl (default http://127.0.0.1:8052, override with DASHAPP_URL). The 11-page smoke test stays independent.
import { chromium } from 'playwright';
import assert from 'node:assert/strict';

const baseURL = process.env.DASHAPP_URL || 'http://127.0.0.1:8052';
const browser = await chromium.launch();
try {
  const page = await browser.newPage({baseURL});
  page.setDefaultTimeout(12000);
  const errors = [];
  page.on('pageerror', e => errors.push(e.message));
  page.on('response', r => { if (r.status() >= 400) errors.push(r.status() + ' ' + r.url()); });
  await page.goto('/');
  const click = id => page.locator('#' + id).click();
  const status = text => page.waitForFunction(value =>
    document.querySelector('#status')?.textContent === value, text);
  await page.locator('#book').getByText('The Time Machine', {exact:true}).first().waitFor();
  const updated = page.waitForResponse(r => new URL(r.url()).pathname.endsWith('/_dash-update-component') &&
    r.request().postDataJSON()?.output === 'books.children');
  await click('add');
  const body = await (await updated).json();
  assert.equal(body.response.books.children.operations[0].operation, 'Append');
  await click('add');
  await page.locator('#books li').nth(1).waitFor();
  await click('count');
  await status('Book count: 2');
  await click('clear');
  await status('List cleared.');
  assert.equal(await page.locator('#books li').count(), 0);
  await click('note');
  await status('Added note 1');
  assert.equal(await page.locator('#notes').innerText(), 'Reading note 1');
  await page.evaluate(() => window.dash_clientside.set_props('book', {value: null}));
  await click('add');
  await status('Choose a book first.');
  await page.getByText('View a sample review').click();
  await page.getByText('Review 42', {exact:true}).waitFor();
  await page.getByText('Edition: first', {exact:true}).waitFor();
  await page.reload();
  await page.getByText('Review 42', {exact:true}).waitFor();
  assert.equal(await page.title(), 'Book review');
  assert.equal(await page.locator('meta[name=description]').getAttribute('content'), "A reader's notes");
  assert.deepEqual(errors, []);
  console.log('Passed partial updates, duplicate outputs, side effects, error recovery and Pages.');
} finally {
  await browser.close();
}
