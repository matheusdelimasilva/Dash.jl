// /core: every dcc_* demo, including uploads, downloads, dialogs, clipboard and geolocation.
import fs from 'node:fs';
import path from 'node:path';
import { test, expect } from '../support/fixtures';
import { REPO_ROOT } from '../support/env';
import {
  byId,
  chooseDropdown,
  gotoRoute,
  markWindow,
  openDropdown,
  pointPosition,
  sliderKeys,
  waitForPage,
  waitPreJson,
  windowMarked,
} from '../support/dash';

test.beforeEach(async ({ page, diag }) => {
  await gotoRoute(page, diag, '/core');
});

test('dropdowns: single, multi, disabled option and search_value', async ({ page, diag }) => {
  await waitPreJson(page, 'cc-dropdown-output', (v) => v.single === 'MTL' && v.multi.join() === 'a,c');
  await chooseDropdown(page, 'cc-dropdown-single', 'New York City');
  await waitPreJson(page, 'cc-dropdown-output', (v) => v.single === 'NYC');
  // The disabled option cannot be picked.
  const disabled = (await openDropdown(page, 'cc-dropdown-single')).getByRole('option', { name: 'San Francisco' });
  await expect(disabled.getByRole('radio')).toBeDisabled();
  await disabled.click({ force: true });
  await page.keyboard.press('Escape');
  await diag.idle();
  await waitPreJson(page, 'cc-dropdown-output', (v) => v.single === 'NYC');

  await chooseDropdown(page, 'cc-dropdown-multi', 'Option E');
  await waitPreJson(page, 'cc-dropdown-output', (v) => v.multi.join() === 'a,c,e');
  const multi = await openDropdown(page, 'cc-dropdown-multi');
  await multi.getByRole('searchbox').fill('Option G');
  await waitPreJson(page, 'cc-dropdown-output', (v) => v.search_value === 'Option G');
  await expect(multi.getByRole('option')).toHaveCount(1);
  await multi.getByRole('option', { name: 'Option G' }).click();
  await waitPreJson(page, 'cc-dropdown-output', (v) => v.multi.join() === 'a,c,e,g');
});

test('sliders: slider, range slider and vertical slider', async ({ page }) => {
  await waitPreJson(page, 'cc-slider-output', (v) => v.slider === 5 && v.rangeslider.join() === '20,60' && v.vertical === 4);
  await sliderKeys(page, 'cc-slider', 'ArrowRight', 3);
  await waitPreJson(page, 'cc-slider-output', (v) => v.slider === 6.5);
  // Dash 4 counts pushable=10 in steps, so with step 5 it keeps the handles 50 apart and
  // refuses any move that ends closer than that. 20–60 starts below it: Home gets out.
  await sliderKeys(page, 'cc-rangeslider', 'Home', 1, 0);
  await waitPreJson(page, 'cc-slider-output', (v) => v.rangeslider.join() === '0,60');
  await sliderKeys(page, 'cc-rangeslider', 'ArrowRight', 1, 0);
  await waitPreJson(page, 'cc-slider-output', (v) => v.rangeslider.join() === '5,60');
  await sliderKeys(page, 'cc-rangeslider', 'ArrowRight', 2, 1);
  await waitPreJson(page, 'cc-slider-output', (v) => v.rangeslider.join() === '5,70');
  // No step is given for the vertical slider; its default step differs between dcc
  // versions, so compare with what the handle reports.
  await sliderKeys(page, 'cc-slider-vertical', 'ArrowUp', 2);
  const now = Number(await byId(page, 'cc-slider-vertical').getByRole('slider').getAttribute('aria-valuenow'));
  expect(now).toBeGreaterThan(4);
  await waitPreJson(page, 'cc-slider-output', (v) => v.vertical === now);
});

test('input types, debounce and n_submit', async ({ page }) => {
  await waitPreJson(page, 'cc-input-output', (v) => v.number === 3 && v.range === 7);
  await byId(page, 'cc-input-number').fill('4.5');
  await waitPreJson(page, 'cc-input-output', (v) => v.number === 4.5);
  for (const [t, value] of [
    ['password', 's3cret'],
    ['email', 'me@example.com'],
    ['search', 'query'],
    ['tel', '+1 555 0100'],
    ['url', 'https://julialang.org'],
  ]) {
    await byId(page, `cc-input-${t}`).fill(value);
    await waitPreJson(page, 'cc-input-output', (v) => v[t] === value);
  }
  // type=range: the value is the DOM string (baseline dcc sends "7.1" after one step).
  await byId(page, 'cc-input-range').focus();
  await page.keyboard.press('ArrowRight');
  const range = await byId(page, 'cc-input-range').inputValue();
  expect(Number(range)).toBeGreaterThan(7);
  await waitPreJson(page, 'cc-input-output', (v) => String(v.range) === range);
  // debounce=true: the text value is sent on Enter, together with n_submit.
  await byId(page, 'cc-input-text').fill('debounced');
  await page.waitForTimeout(500);
  await waitPreJson(page, 'cc-input-output', (v) => v.text === '');
  await byId(page, 'cc-input-text').press('Enter');
  await waitPreJson(page, 'cc-input-output', (v) => v.text === 'debounced');
  await byId(page, 'cc-input-number').fill('5');
  await waitPreJson(page, 'cc-input-output', (v) => v.number === 5 && v['text.n_submit'] === 1);
});

test('textarea value and n_blur', async ({ page }) => {
  await waitPreJson(page, 'cc-textarea-output', (v) => v.lines === 2 && v.chars === 17);
  await byId(page, 'cc-textarea').fill('a\nb\nc');
  await waitPreJson(page, 'cc-textarea-output', (v) => v.lines === 3 && v.chars === 5);
  await byId(page, 'cc-textarea').blur();
  await waitPreJson(page, 'cc-textarea-output', (v) => v.n_blur === 1);
});

test('checklist and radio items', async ({ page }) => {
  await waitPreJson(page, 'cc-check-output', (v) => v.checklist.join() === 'NYC' && v.radioitems === 'b');
  await byId(page, 'cc-checklist').getByLabel('Montréal').check();
  await waitPreJson(page, 'cc-check-output', (v) => v.checklist.join() === 'NYC,MTL');
  await byId(page, 'cc-checklist').getByLabel('New York').uncheck();
  await waitPreJson(page, 'cc-check-output', (v) => v.checklist.join() === 'MTL');
  await expect(byId(page, 'cc-checklist').getByLabel('Disabled')).toBeDisabled();
  await byId(page, 'cc-radioitems').getByLabel('c', { exact: true }).check();
  await waitPreJson(page, 'cc-check-output', (v) => v.radioitems === 'c');
});

test('date pickers: single and range', async ({ page }) => {
  await waitPreJson(page, 'cc-date-output', (v) => v.single === '2024-06-15' && v.nights === 7);
  const single = byId(page, 'cc-date-single');
  await expect(single).toHaveValue('15/06/2024');
  await single.click();
  await single.fill('20/06/2024');
  await single.press('Enter');
  await waitPreJson(page, 'cc-date-output', (v) => v.single === '2024-06-20');
  await page.keyboard.press('Escape');
  await expect(page.locator('.dash-datepicker-content')).toBeHidden();

  // Range: pick the start and end days in the calendar.
  await byId(page, 'cc-date-range').click();
  const june = page.locator('.dash-datepicker-calendar').first();
  await june.getByText('3', { exact: true }).click();
  await june.getByText('13', { exact: true }).click();
  await waitPreJson(page, 'cc-date-output', (v) => v.start_date === '2024-06-03' && v.end_date === '2024-06-13' && v.nights === 10);
});

test('upload several files', async ({ page }) => {
  const png = fs.readFileSync(path.join(REPO_ROOT, 'assets', 'logo.png'));
  await byId(page, 'cc-upload').locator('input[type=file]').setInputFiles([
    { name: 'notes.txt', mimeType: 'text/plain', buffer: Buffer.from('hello upload ✓') },
    { name: 'logo.png', mimeType: 'image/png', buffer: png },
  ]);
  const table = byId(page, 'cc-upload-table');
  await expect(table.locator('tbody tr')).toHaveCount(2);
  const rows = table.locator('tbody tr');
  await expect(rows.nth(0).locator('td').nth(0)).toHaveText('notes.txt');
  await expect(rows.nth(0).locator('td').nth(1)).toHaveText('data:text/plain;base64');
  await expect(rows.nth(0).locator('td').nth(2)).toHaveText(String(Buffer.byteLength('hello upload ✓')));
  await expect(rows.nth(0).locator('td').nth(4)).toHaveText('hello upload ✓');
  await expect(rows.nth(1).locator('td').nth(0)).toHaveText('logo.png');
  await expect(rows.nth(1).locator('td').nth(2)).toHaveText(String(png.length));
  await expect(rows.nth(1).locator('img')).toHaveJSProperty('complete', true);
  expect(await rows.nth(1).locator('img').evaluate((i: HTMLImageElement) => i.naturalWidth)).toBeGreaterThan(0);
});

test('downloads: send_string, writer function, send_bytes, send_file', async ({ page }) => {
  const cases: [string, string, (b: Buffer) => void][] = [
    ['cc-dl-text', 'hello.txt', (b) => expect(b.toString('utf8')).toMatch(/^Hello from Dash\.jl at \d{4}-\d\d-\d\dT/)],
    ['cc-dl-csv', 'sales.csv', (b) => {
      const lines = b.toString('utf8').trim().split('\n');
      expect(lines[0]).toMatch(/^id,region,product/);
      expect(lines.length).toBeGreaterThan(10);
    }],
    ['cc-dl-bytes', 'bytes.bin', (b) => expect([...b]).toEqual([...Array(256).keys()])],
    ['cc-dl-file', 'dashapp-logo.svg', (b) => expect(b.equals(fs.readFileSync(path.join(REPO_ROOT, 'assets', 'logo.svg')))).toBe(true)],
  ];
  for (const [btn, filename, check] of cases) {
    const [download] = await Promise.all([page.waitForEvent('download'), byId(page, btn).click()]);
    expect(download.suggestedFilename()).toBe(filename);
    const file = await download.path();
    check(fs.readFileSync(file!));
  }
});

test('markdown renders text, tables, code, math and raw HTML', async ({ page }) => {
  const md = byId(page, 'cc-markdown');
  await expect(md.locator('h3')).toHaveText('Markdown rendering');
  await expect(md.locator('strong').first()).toHaveText('bold');
  await expect(md.locator('del, s').first()).toHaveText('strikethrough');
  await expect(md.locator('table tbody tr')).toHaveCount(2);
  await expect(md.locator('pre code')).toContainText('callback!(app, Output("out", "children")');
  await expect(md.locator('blockquote')).toContainText('Block quote');
  await expect(md.locator('a[href="/plots/basic"]')).toHaveAttribute('target', '_self');
  await expect(md).toContainText('Raw HTML (dangerously_allow_html=true)');
  // The baseline (dcc 2.10) keeps the text but drops the inline <span style> element.
  const styled = await md.locator('span[style*="crimson"]').count();
  test.info().annotations.push({ type: 'observed', description: `raw HTML <span style="color:crimson"> kept: ${styled > 0}` });
  // mathjax=true typesets both formulas.
  await expect(md.locator('mjx-container, .MathJax, .MathJax_Display')).toHaveCount(2, { timeout: 30_000 });
});

test('tabs: callback content, deep link, disabled tab, embedded vertical tabs', async ({ page, diag }) => {
  await expect(byId(page, 'cc-tab-inputs-content')).toBeVisible();
  await byId(page, 'cc-tabs').getByText('Markdown', { exact: true }).click();
  await expect(byId(page, 'cc-tab-markdown-content')).toContainText('Markdown inside a tab.');
  await byId(page, 'cc-tabs').getByText('Disabled', { exact: true }).click({ force: true });
  await diag.idle();
  await expect(byId(page, 'cc-tab-markdown-content')).toBeVisible();
  await byId(page, 'cc-tabs').getByText('Upload', { exact: true }).click();
  await expect(byId(page, 'cc-tab-upload-content')).toBeVisible();
  await expect(page.getByText('Embedded content one')).toBeVisible();
  await byId(page, 'cc-tabs-embedded').getByText('Two', { exact: true }).click();
  await expect(page.getByText('Embedded content two')).toBeVisible();
  await expect(page.getByText('Embedded content one')).toBeHidden();
  // Deep link
  await gotoRoute(page, diag, '/core?tab=markdown');
  await expect(byId(page, 'cc-tab-markdown-content')).toBeVisible();
});

test('dcc_loading shows spinners during a slow callback', async ({ page }) => {
  await byId(page, 'cc-loading-btn').click();
  // The children are replaced by spinners while the 1 s callback runs.
  await expect(page.locator('[data-dash-is-loading="true"]').first()).toBeAttached();
  for (const t of ['default', 'circle', 'dot', 'cube', 'graph']) {
    await expect(byId(page, `cc-loading-${t}`)).toHaveText(`${t} ✓ (1)`);
  }
  await expect(page.locator('[data-dash-is-loading="true"]')).toHaveCount(0);
});

test('confirm dialogs: OK, Cancel and provider', async ({ page }) => {
  const out = byId(page, 'cc-confirm-output');
  page.once('dialog', (d) => {
    expect(d.message()).toBe('Are you sure? (dcc_confirmdialog)');
    void d.accept();
  });
  await byId(page, 'cc-confirm-btn').click();
  await expect(out).toHaveText('dialog OK: 1, dialog cancel: 0, provider OK: 0');
  page.once('dialog', (d) => void d.dismiss());
  await byId(page, 'cc-confirm-btn').click();
  await expect(out).toHaveText('dialog OK: 1, dialog cancel: 1, provider OK: 0');
  page.once('dialog', (d) => {
    expect(d.message()).toBe('Confirm through the provider?');
    void d.accept();
  });
  await byId(page, 'cc-confirm-provider').getByRole('button').click();
  await expect(out).toHaveText('dialog OK: 1, dialog cancel: 1, provider OK: 1');
});

test('clipboard: target_id and content from a callback', async ({ page, context, baseURL }) => {
  await context.grantPermissions(['clipboard-read', 'clipboard-write'], { origin: baseURL });
  await byId(page, 'cc-clipboard-target').click();
  await expect.poll(() => page.evaluate(() => navigator.clipboard.readText())).toBe('Copy me to the clipboard');
  await byId(page, 'cc-clipboard-callback').click();
  await expect
    .poll(() => page.evaluate(() => navigator.clipboard.readText()))
    .toMatch(/^Clipboard content generated by a Julia callback \(click #1\) at /);
});

test('dcc_tooltip follows graph hover', async ({ page }) => {
  await expect(byId(page, 'cc-tooltip-graph').locator('.main-svg').first()).toBeVisible();
  const city = await byId(page, 'cc-tooltip-graph').locator('.js-plotly-plot').evaluate((gd: any) => gd.data[0].text[2]);
  const pos = await pointPosition(page, 'cc-tooltip-graph', 0, 2);
  await page.mouse.move(pos.x - 30, pos.y - 30);
  await page.mouse.move(pos.x, pos.y, { steps: 6 });
  const tip = byId(page, 'cc-tooltip');
  await expect(tip).toContainText(city);
  await expect(tip).toContainText('population:');
  await expect(tip).toBeVisible();
  // clear_on_unhover=true hides it again.
  await page.mouse.move(pos.x - 60, pos.y + 80, { steps: 6 });
  await page.mouse.move(5, 5, { steps: 4 });
  await expect(tip.getByText(city)).toBeHidden();
});

test('dcc_link: client-side, refresh=true and external target', async ({ page, diag }) => {
  await markWindow(page);
  await byId(page, 'cc-link-spa').click();
  await expect(page.locator('#page-content .page-header h2')).toHaveText('DataTable');
  expect(await windowMarked(page)).toBe(true);
  await page.goBack();
  await waitForPage(page, diag);
  await byId(page, 'cc-link-refresh').click();
  await waitForPage(page, diag);
  await expect(page.locator('#page-content .page-header h2')).toHaveText('DataTable');
  expect(await windowMarked(page), 'refresh=true reloads the page').toBe(false);
  await page.goBack();
  await waitForPage(page, diag);
  await expect(byId(page, 'cc-link-external')).toHaveAttribute('href', 'https://dash.plotly.com');
  await expect(byId(page, 'cc-link-external')).toHaveAttribute('target', '_blank');
});

test('dcc_geolocation reports a position', async ({ page, context, baseURL, diag }) => {
  // Without permission the component reports an error on mount.
  await expect(byId(page, 'cc-geo-output')).toHaveText(/^(No position yet\.|Geolocation error: )/);
  await context.grantPermissions(['geolocation'], { origin: baseURL });
  await context.setGeolocation({ latitude: 51.5072, longitude: -0.1276 });
  await page.reload();
  await waitForPage(page, diag);
  await expect(byId(page, 'cc-geo-output')).toHaveText(/^lat 51\.5072, lon -0\.1276 at /);
  await context.setGeolocation({ latitude: -23.5505, longitude: -46.6333 });
  await byId(page, 'cc-geo-btn').click();
  await expect(byId(page, 'cc-geo-output')).toHaveText(/^lat -23\.5505, lon -46\.6333 at /);
});

test('dcc_logoutbutton renders a form posting to logout_url', async ({ page }) => {
  const logout = byId(page, 'cc-logout');
  await expect(logout).toBeVisible();
  const form = page.locator('form:has([id="cc-logout"]), form[id="cc-logout"]').first();
  await expect(form).toHaveAttribute('method', /post/i);
  await expect(form).toHaveAttribute('action', '/');
  await expect(page.getByRole('button', { name: 'dcc_logoutbutton (posts to /)' })).toBeVisible();
});
