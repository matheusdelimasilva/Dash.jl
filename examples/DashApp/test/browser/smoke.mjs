// Run against the existing development server. Pass paths for a focused recheck.
import { chromium } from 'playwright';
import assert from 'node:assert/strict';

const baseURL = process.env.DASHAPP_URL || 'http://127.0.0.1:8050';
const routes = ['/', '/callbacks', '/bootstrap', '/html', '/table', '/core',
  '/plots/basic', '/plots/scientific', '/plots/maps', '/plots/interactive', '/plots/formats', '/unknown'];
const browser = await chromium.launch({args: ['--enable-unsafe-swiftshader']});
const page = await browser.newPage({baseURL});
page.setDefaultTimeout(10000);
const failures = new Set();
page.on('pageerror', e => failures.add(e.message));
page.on('response', r => {
  if (!r.ok() && r.status() >= 400 && r.url().startsWith(baseURL)) failures.add(r.status() + ' ' + r.url());
});
const shown = (id, visible = true) => page.waitForFunction(([id, v]) =>
  document.getElementById(id)?.classList.contains('show') === v, [id, visible]);

async function check(path) {
  await page.setViewportSize({width: 1360, height: 890});
  await page.goto(path, {waitUntil:'domcontentloaded'});
  await page.locator(path === '/unknown' ? '#not-found' : ':is(#page-content, #_pages_content) .page-header h2').waitFor({timeout:45000});
  if (path === '/') {
    const versions = await page.evaluate(() => [
      JSON.parse(document.getElementById('_dash-config').textContent).dash_version, window.React.version, window.Plotly.version]);
    console.log('Dash, React, Plotly.js', versions);
    assert.equal(versions[0], '4.5.2');
    assert.match(versions[1], /^18\./);
    assert.equal(versions[2], '4.3.1');
    await page.setViewportSize({width:390, height:840});
    await shown('sidebar-collapse');
    await page.locator('#sidebar-toggle').click();
    await shown('sidebar-collapse', false);
  } else if (path === '/callbacks') {
    await page.locator('#cb-basic-input').fill('smoke');
    await page.getByText('You typed: smoke', {exact:true}).waitFor();
  } else if (path === '/bootstrap') {
    for (const [button, target, visible] of [['collapse-btn','collapse',true],['fade-btn','fade',false],['offcanvas-open','offcanvas',true]]) {
      await page.locator('#bs-' + button).click();
      await shown('bs-' + target, visible);
    }
  } else if (path === '/html') {
    await page.waitForFunction(() => document.querySelector('#ht-img-svg')?.naturalWidth > 0);
  } else if (path === '/table') {
    await page.locator('#dt-native td').first().waitFor();
  } else if (path === '/core') {
    await page.locator('#cc-logout').waitFor();
  } else if (path === '/plots/maps') {
    await page.waitForFunction(() => ['pm-tile', 'pm-density'].every((id, i) =>
      document.querySelector('#' + id + ' .js-plotly-plot')?._fullData?.[0]?.type === ['scattermap', 'densitymap'][i]));
  } else if (path === '/plots/formats') {
    await page.locator('#ff-static-legacy_title .gtitle', {hasText:'Legacy layout.title as a plain string'}).waitFor();
  } else if (path.startsWith('/plots/')) {
    await page.waitForFunction(() => [...document.querySelectorAll('.js-plotly-plot')].some(g => g._fullData?.length > 0));
  }
  const errors = await page.locator('.dash-fe-error__title').allTextContents();
  const badge = await page.locator('.test-devtools-error-count').allTextContents();
  if (errors.length || badge.some(x => Number.parseInt(x, 10) > 0)) {
    throw new Error('Dash dev tools errors ' + JSON.stringify({badge, errors}));
  }
  console.log('OK', path);
}
try {
  for (const path of process.argv.length > 2 ? process.argv.slice(2) : routes) {
    try { await check(path); }
    catch (e) {
      failures.add(path + ' ' + e.message.slice(0, 240));
      console.error([...failures].at(-1));
      // A failed app startup affects every route. Avoid repeating the same timeout.
      if (!(await page.locator('#app-root').count())) break;
    }
  }
} finally { await browser.close(); }
if (failures.size) { console.error([...failures]); process.exitCode = 1; }
