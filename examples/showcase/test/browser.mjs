// Checks every page and every demo in a real browser, against a running app:
//   julia -t auto --project=. run.jl        (in one terminal)
//   node test/browser.mjs                   (in another; SHOTS=folder also saves screenshots)
//   node test/browser.mjs jobs pages        (only these checks)
// Uses Playwright from examples/DashApp/test/browser.
import { createRequire } from 'node:module';
import assert from 'node:assert/strict';
const { chromium } = createRequire(new URL('../../DashApp/test/browser/package.json', import.meta.url))('playwright');

const base = process.env.SHOWCASE_URL || 'http://127.0.0.1:8060', shots = process.env.SHOTS;
const browser = await chromium.launch();
const failures = [], only = process.argv.slice(2);

async function check(name, path, run, options = {}) {
  if (only.length && !only.includes(name)) return;
  const page = await browser.newPage({ viewport: { width: 1360, height: 900 }, ...options });
  page.setDefaultTimeout(7000);
  const errors = [];
  page.on('pageerror', e => errors.push(e.message));
  page.on('console', m => m.type() === 'error' && errors.push(m.text().slice(0, 400)));
  page.on('response', r => r.status() >= 400 && r.url().startsWith(base) && errors.push(`${r.status()} ${r.url()}`));
  const has = (id, text) => page.waitForFunction(([i, t]) => new RegExp(t).test(document.getElementById(i)?.textContent || ''), [id, text]);
  const text = id => page.locator(`#${id}`).textContent();
  const click = id => page.locator(`#${id}`).click();
  try {
    await page.goto(base + path);
    await page.locator('h1').waitFor();
    const open = await page.locator('details.how[open]').count();
    assert.equal(open, 0, 'instructions are closed at first');
    const said = await run({ page, has, text, click });
    const wide = await page.evaluate(() => document.documentElement.scrollWidth - innerWidth);
    assert.ok(wide <= 0, `page scrolls sideways by ${wide}px`);
    if (shots) await page.screenshot({ path: `${shots}/${name}.png`, fullPage: true });
    assert.deepEqual(errors, []);
    console.log(`ok    ${name}${said ? '  ' + said : ''}`);
  } catch (e) {
    failures.push(name);
    if (shots) await page.screenshot({ path: `${shots}/${name}-failed.png`, fullPage: true }).catch(() => {});
    console.log(`FAIL  ${name}\n${e.message.split("\n").slice(0, 4).join("\n")}\n${errors.map(x => x.slice(0, 300)).join('\n')}`);
  }
  await page.close();
}

const sent = t => Number(t.match(/(\d+) sent/)[1]);

// These keep the server's threads busy, so they run one at a time.
await check('home', '/', async ({ page, has, text, click }) => {
  await has('field-status', 'sent so far');
  const before = sent(await text('field-status')), t = Date.now();
  await page.waitForTimeout(3000);
  const rate = (sent(await text('field-status')) - before) / ((Date.now() - t) / 1000);
  assert.ok(rate > 8, `only ${rate.toFixed(1)} pictures a second`);
  // Drawing cuts through the pattern: the drawn cells turn dark.
  const dark = () => page.evaluate(() => {
    const c = document.getElementById('field'), d = c.getContext('2d').getImageData(200, 40, 40, 6).data;
    let s = 0; for (let i = 1; i < d.length; i += 4) s += d[i]; return s / (d.length / 4);
  });
  const was = await dark(), box = await page.locator('#field').boundingBox(), k = Math.max(box.width / 336, box.height / 176);
  const at = (x, y) => [box.x + (box.width - 336 * k) / 2 + x * k, box.y + (box.height - 176 * k) / 2 + y * k];
  await page.mouse.move(...at(195, 43)); await page.mouse.down();
  await page.mouse.move(...at(245, 43), { steps: 25 }); await page.mouse.up();
  await page.waitForTimeout(150);
  assert.ok((await dark()) < was * 0.8, 'drawing changes the picture');
  await page.getByText('Maze', { exact: true }).click();
  await page.waitForTimeout(2500);
  await click('pause'); await has('field-status', 'Paused'); await has('pause', 'Resume');
  await click('pause'); await has('field-status', 'sent so far');
  // Leaving and coming back starts one fresh run.
  await page.getByRole('link', { name: 'Upgrading', exact: true }).click(); await page.getByRole('heading', { name: 'Upgrade an existing app' }).waitFor();
  await page.getByRole('link', { name: 'Overview' }).click(); await has('field-status', 'sent so far');
  return `${rate.toFixed(0)} pictures a second`;
});
await check('live', '/live', async ({ page, has, text, click }) => {
  await click('fit-run'); await has('fit-new-note', 'Step \\d+ of 36');
  const first = await text('fit-new-note'), old = await text('fit-old-note');
  assert.match(old, /Nothing to see/);
  await has('fit-new-note', 'Step 2\\d of'); if (shots) await page.screenshot({ path: `${shots}/live-running.png` });
  await has('fit-new-note', 'Step 36'); await has('fit-old-note', 'Done');
  return `${first} -> ${await text('fit-new-note')}`;
});
await check('jobs', '/jobs', async ({ page, has, text, click }) => {
  // An earlier run may have stored the answer for this setting: move on until one has to be computed.
  const slider = page.locator('#tolerance [role=slider]').first();
  const run = async () => {
    const before = await text('job-note');
    await click('job-run');
    return (await page.waitForFunction(old => {
      const note = document.getElementById('job-note').textContent;
      if (/million of 500/.test(note)) return 'computing';
      return note !== old && /Computed at/.test(note) && !document.getElementById('job-run').disabled && 'stored';
    }, before)).jsonValue();
  };
  for (let i = 0; i < 5 && (await run()) === 'stored'; i++) await slider.press('ArrowRight');
  await page.waitForFunction(() => /took \d+ ms/.test(document.getElementById('beat-note').textContent));
  const beat = await text('beat-note');
  if (shots) await page.screenshot({ path: `${shots}/jobs-running.png` });
  await has('job-title', '% of assemblies'); await has('job-note', 'Computed at');
  const note = await text('job-note'), t = Date.now();
  await click('job-run'); await page.waitForTimeout(700); await has('job-note', 'Computed at');
  assert.equal(await text('job-note'), note, 'the stored answer comes back');
  await slider.press('ArrowRight'); await click('job-run'); await has('job-note', 'million of 500'); await click('job-cancel');
  await page.waitForFunction(() => !document.getElementById('job-run').disabled); await has('job-note', 'Cancelled');
  await page.waitForTimeout(700); await has('job-note', 'Cancelled');
  return `${await text('job-title')}; ${note}; ${beat}`;
});

await Promise.all([
  check('updates', '/updates', async ({ has, text, click, page }) => {
    await page.locator('#big-chart .main-svg').first().waitFor();
    await click('move-old'); await has('old-text', 'moved'); await click('move-new'); await has('new-text', 'moved');
    // Again, so the numbers do not include Julia compiling the callbacks.
    await click('move-old'); await page.waitForTimeout(1500); await click('move-new'); await page.waitForTimeout(500);
    const y = await page.evaluate(() => document.querySelector('#big-chart .js-plotly-plot').layout.shapes[0].y0);
    assert.equal(y, 95);
    return `${await text('old-text')} | ${await text('new-text')}`;
  }),
  check('callbacks', '/callbacks', async ({ page, has, click, text }) => {
    const items = n => page.waitForFunction(k => document.querySelectorAll('#items li').length === k, n);
    await click('item-add'); await items(3); await has('item-status', 'Added “Label the panel”');
    await click('item-undo'); await items(2); await has('item-status', 'Removed');
    await page.locator('#item').fill(''); await click('item-add'); await has('item-status', 'type something');
    await click('item-clear'); await items(0); await click('item-undo'); await has('item-status', 'Nothing left');
    await has('box-volume', '168'); await page.locator('[role=slider]').first().press('ArrowRight'); await has('box-changed', 'Width');
    return text('box-volume');
  }),
  check('pages', '/pages', async ({ page, has }) => {
    await has('preview-card', 'Saturn · Dash.jl showcase'); await has('preview-card', 'Size, year and gravity of Saturn');
    await page.getByText('Long jobs', { exact: true }).last().click(); await has('preview-card', 'Heavy work');
    await page.getByRole('link', { name: 'Mars' }).click(); await page.getByRole('heading', { name: 'Mars' }).waitFor();
    await page.waitForFunction(() => document.title.startsWith('Mars'));
    await page.getByRole('link', { name: 'Show miles' }).click(); await page.getByText('4,220 mi').waitFor();
    await page.goBack(); await page.getByText('6,792 km').waitFor(); await page.goBack();
    const old = await page.request.get(base + '/planets', { maxRedirects: 0 });
    assert.equal(old.status(), 301);
  }),
  check('not-found', '/no-such-page', async ({ page }) => { await page.getByRole('heading', { name: 'There is no page here' }).waitFor(); }),
  check('components', '/components', async ({ page, has, click, text }) => {
    await has('grid-total', '500 parts');
    const total = await text('grid-total');
    await page.locator('.ag-floating-filter input').first().fill('Gear'); await page.waitForFunction(t => document.getElementById('grid-total').textContent !== t, total);
    await page.locator('#points').scrollIntoViewIfNeeded();
    const box = await page.locator('#points .nsewdrag').boundingBox();
    await page.mouse.click(box.x + box.width * 0.2, box.y + box.height * 0.1);
    await page.waitForFunction(() => document.querySelector('#points .js-plotly-plot').data[1].x.length === 4);
    await click('load-quick'); await has('load-result', '0.1'); await click('load-slow');
    await page.waitForTimeout(900); assert.ok(await page.locator('.dash-default-spinner, .dash-spinner, .dash-loading').count() > 0, 'spinner shows');
    await has('load-result', '2.0');
    return `${total} -> ${await text('grid-total')}`;
  }),
  check('custom', '/custom', async ({ page, click }) => {
    await page.getByText('= 1.2 m', { exact: true }).waitFor(); await click('measure-add');
    await page.locator('.measure').nth(3).waitFor(); await page.getByText('= 0.001 m').waitFor();
    const y = () => page.evaluate(() => Math.max(...document.querySelector('#settling .js-plotly-plot').data[0].y));
    await page.locator('#settling .main-svg').first().waitFor();
    const before = await y(); await page.locator('#damping').focus();
    for (let i = 0; i < 8; i++) await page.keyboard.press('ArrowUp');
    await page.waitForFunction(b => Math.max(...document.querySelector('#settling .js-plotly-plot').data[0].y) < b - 0.2, before);
    return `overshoot ${before} -> ${await y()}`;
  }),
  check('connect', '/connect', async ({ page, has, click, text }) => {
    const list = await page.request.post(base + '/_mcp', { data: { jsonrpc: '2.0', id: 1, method: 'tools/list' } });
    const tool = (await list.json()).result.tools.find(t => t.name === 'beam_deflection');
    assert.equal(tool?.inputSchema.properties.load.type, 'number', 'assistants can find the tool');
    await has('sag', 'mm'); await click('ask'); await has('script-answer', 'mm'); await has('ai-answer', 'mm');
    const sag = await text('sag'); await has('script-answer', sag); await has('ai-answer', sag);
    await click('ask-health'); await has('route-answer', 'OK'); await click('ask-status'); await has('route-answer', 'uptime');
    await page.locator('#load').fill(''); await has('sag', 'Enter both numbers'); await page.locator('#load').fill('40');
    return `${sag} on all three`;
  }),
  check('upgrade', '/upgrade', async ({ page }) => {
    await page.locator('#old-chart .gtitle').getByText('Parts tested per day').waitFor();
  }),
]);

// "Show all instructions" opens every section and keeps doing so on the next page.
await check('instructions', '/callbacks', async ({ page }) => {
  await page.getByText('Show all instructions').click();
  await page.waitForFunction(() => document.querySelectorAll('details.how[open]').length === 2);
  assert.match(await page.locator('.code pre').first().textContent(), /allow_duplicate = true/);
  await page.getByRole('link', { name: 'Your own components' }).click();
  await page.waitForFunction(() => document.querySelector('h1').textContent.includes('your own') && document.querySelectorAll('details.how[open]').length === 2);
});
await Promise.all(['/', '/live', '/updates', '/components', '/custom', '/connect'].map(path =>
  check('phone' + path.replace('/', '-'), path, async ({ page }) => { await page.waitForTimeout(1200); }, { viewport: { width: 390, height: 844 } })));

await browser.close();
if (failures.length) { console.log(`\n${failures.length} failed: ${failures.join(', ')}`); process.exit(1); }
console.log('\nAll checks passed');
