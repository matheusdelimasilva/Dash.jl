// /callbacks: every demo on the page, driven through the browser.
import { test, expect } from '../support/fixtures';
import { byId, chooseDropdown, gotoRoute, preJson, sliderKeys, waitForPage, waitPreJson } from '../support/dash';

test.beforeEach(async ({ page, diag }) => {
  await gotoRoute(page, diag, '/callbacks');
});

test('basic input → output', async ({ page }) => {
  await byId(page, 'cb-basic-input').fill('Hello, Dash.jl ✓');
  await expect(byId(page, 'cb-basic-output')).toHaveText('You typed: Hello, Dash.jl ✓');
  await byId(page, 'cb-basic-input').fill('');
  await expect(byId(page, 'cb-basic-output')).toHaveText('You typed:');
});

test('multiple inputs and outputs (dropdown + sliders)', async ({ page }) => {
  await expect(byId(page, 'cb-multi-result')).toHaveText('7');
  await expect(byId(page, 'cb-multi-expr')).toHaveText('3 + 4');
  await chooseDropdown(page, 'cb-multi-op', 'multiply');
  await expect(byId(page, 'cb-multi-result')).toHaveText('12');
  await expect(byId(page, 'cb-multi-expr')).toHaveText('3 × 4');
  await sliderKeys(page, 'cb-multi-a', 'ArrowRight', 2);
  await expect(byId(page, 'cb-multi-expr')).toHaveText('5 × 4');
  await expect(byId(page, 'cb-multi-result')).toHaveText('20');
  await chooseDropdown(page, 'cb-multi-op', 'power');
  await expect(byId(page, 'cb-multi-result')).toHaveText('625');
  await expect(byId(page, 'cb-multi-expr')).toHaveText('5 ^ 4');
});

test('State is only sent with the button', async ({ page, diag }) => {
  await expect(byId(page, 'cb-state-output')).toBeEmpty();
  await byId(page, 'cb-state-input').fill('first');
  await diag.idle();
  await expect(byId(page, 'cb-state-output')).toBeEmpty();
  await byId(page, 'cb-state-submit').click();
  await expect(byId(page, 'cb-state-output')).toHaveText('Submitted #1: first');
  await byId(page, 'cb-state-input').fill('second');
  await byId(page, 'cb-state-submit').click();
  await expect(byId(page, 'cb-state-output')).toHaveText('Submitted #2: second');
});

test('chained callbacks update options, value and output', async ({ page }) => {
  await expect(byId(page, 'cb-chain-output')).toHaveText('São Paulo is a city in Brazil');
  await chooseDropdown(page, 'cb-chain-country', 'Norway');
  await expect(byId(page, 'cb-chain-output')).toHaveText('Oslo is a city in Norway');
  await chooseDropdown(page, 'cb-chain-city', 'Tromsø');
  await expect(byId(page, 'cb-chain-output')).toHaveText('Tromsø is a city in Norway');
  await chooseDropdown(page, 'cb-chain-country', 'Kenya');
  await expect(byId(page, 'cb-chain-output')).toHaveText('Nairobi is a city in Kenya');
});

test('PreventUpdate answers 204 and no_update leaves one output alone', async ({ page, diag }) => {
  const even = byId(page, 'cb-prevent-even');
  const always = byId(page, 'cb-prevent-always');
  await expect(even).toHaveText('2');
  await expect(always).toHaveText('2');
  await byId(page, 'cb-prevent-input').fill('7');
  await expect(always).toHaveText('7');
  await expect(even).toHaveText('2');
  await byId(page, 'cb-prevent-input').fill('8');
  await expect(even).toHaveText('8');
  await expect(always).toHaveText('8');
  const before = diag.callbackResponses.length;
  await byId(page, 'cb-prevent-input').fill('-3');
  await expect.poll(() => diag.callbackResponses.slice(before).some((r) => r.status === 204)).toBe(true);
  await diag.idle();
  await expect(even).toHaveText('8');
  await expect(always).toHaveText('8');
});

test('callback_context reports triggered, inputs and states', async ({ page }) => {
  await expect(byId(page, 'cb-ctx-last')).toHaveText(/initial/);
  await byId(page, 'cb-ctx-state').fill('state seen by the callback');
  await byId(page, 'cb-ctx-b').click();
  await expect(byId(page, 'cb-ctx-last')).toHaveText('cb-ctx-b.n_clicks');
  let info = await preJson(page, 'cb-ctx-output');
  expect(info.triggered).toEqual([{ prop_id: 'cb-ctx-b.n_clicks', value: 1 }]);
  expect(info.inputs).toEqual({ 'cb-ctx-a.n_clicks': 0, 'cb-ctx-b.n_clicks': 1, 'cb-ctx-c.n_clicks': 0 });
  expect(info.states).toEqual({ 'cb-ctx-state.value': 'state seen by the callback' });
  expect(info.args).toEqual({ a: 0, b: 1, c: 0, state: 'state seen by the callback' });
  expect(info.outputs_list.map((o: any) => `${o.id}.${o.property}`)).toEqual([
    'cb-ctx-output.children',
    'cb-ctx-last.children',
  ]);
  await byId(page, 'cb-ctx-c').click();
  await byId(page, 'cb-ctx-c').click();
  await expect(byId(page, 'cb-ctx-last')).toHaveText('cb-ctx-c.n_clicks');
  info = await waitPreJson(page, 'cb-ctx-output', (v) => v.args?.c === 2);
  expect(info.triggered[0]).toEqual({ prop_id: 'cb-ctx-c.n_clicks', value: 2 });
});

test('prevent_initial_call keeps the layout text until clicked', async ({ page }) => {
  await expect(byId(page, 'cb-pic-output')).toHaveText('Not called yet: this text comes from the layout.');
  await byId(page, 'cb-pic-btn').click();
  await expect(byId(page, 'cb-pic-output')).toHaveText('Called 1 time(s). The initial call was prevented.');
});

test('circular callback keeps slider and input in sync', async ({ page }) => {
  const input = byId(page, 'cb-circ-input');
  const handle = byId(page, 'cb-circ-slider').getByRole('slider');
  await expect(input).toHaveValue('25');
  // Wait for each round trip: the callback writes the slider too, so its answer to one
  // key press would undo a second press made in the meantime.
  for (const value of ['26', '27', '28', '29', '30']) {
    await sliderKeys(page, 'cb-circ-slider', 'ArrowRight', 1);
    await expect(input).toHaveValue(value);
    await expect(handle).toHaveAttribute('aria-valuenow', value);
  }
  await input.fill('77');
  await expect(handle).toHaveAttribute('aria-valuenow', '77');
});

test('pattern matching: ALL, MATCH, ALLSMALLER with added and removed items', async ({ page }) => {
  const summary = byId(page, 'cb-pm-summary');
  const item = (kind: string, i: number) => page.locator(`[id='{"index":${i},"type":"cb-item-${kind}"}']`);
  await expect(summary).toHaveText('2 item(s): item 1 | item 2');
  await expect(item('upper', 1)).toHaveText('ITEM 1');
  await expect(item('cumulative', 2)).toHaveText('chars so far: 12');

  await byId(page, 'cb-pm-add').click();
  await expect(item('input', 3)).toHaveValue('item 3');
  await expect(summary).toHaveText('3 item(s): item 1 | item 2 | item 3');
  await expect(item('cumulative', 3)).toHaveText('chars so far: 18');

  await item('input', 2).fill('xy');
  await expect(item('upper', 2)).toHaveText('XY');
  await expect(item('cumulative', 3)).toHaveText('chars so far: 14');
  await expect(summary).toHaveText('3 item(s): item 1 | xy | item 3');

  await item('remove', 1).click();
  await expect(item('input', 1)).toHaveCount(0);
  await expect(summary).toHaveText('2 item(s): xy | item 3');
  await expect(item('cumulative', 3)).toHaveText('chars so far: 8');

  await byId(page, 'cb-pm-add').click();
  await expect(item('input', 4)).toHaveValue('item 4');
  await expect(summary).toHaveText('3 item(s): xy | item 3 | item 4');
});

test('clientside callbacks (ClientsideFunction and inline JS)', async ({ page }) => {
  await expect(byId(page, 'cb-cs-reversed')).toHaveText('edistneilc');
  await expect(byId(page, 'cb-cs-length')).toHaveText('10');
  await expect(byId(page, 'cb-cs-triggered')).not.toBeEmpty();
  await byId(page, 'cb-cs-input').fill('Dash.jl');
  await expect(byId(page, 'cb-cs-reversed')).toHaveText('lj.hsaD');
  await expect(byId(page, 'cb-cs-length')).toHaveText('7');
  await expect(byId(page, 'cb-cs-triggered')).toHaveText('cb-cs-input.value');
});

test('dcc_interval counts and can be paused', async ({ page }) => {
  const count = byId(page, 'cb-interval-count');
  await expect.poll(async () => Number(await count.textContent())).toBeGreaterThanOrEqual(2);
  await byId(page, 'cb-interval-paused').check();
  await page.waitForTimeout(1200); // let a tick already in flight land
  const paused = Number(await count.textContent());
  await page.waitForTimeout(2500);
  expect(Number(await count.textContent()), 'no ticks while disabled').toBe(paused);
  await byId(page, 'cb-interval-paused').uncheck();
  await expect.poll(async () => Number(await count.textContent())).toBeGreaterThan(paused);
});

test('dcc_store memory, session and local storage', async ({ page, diag }) => {
  await byId(page, 'cb-store-input').fill('kept value');
  await byId(page, 'cb-store-save').click();
  const saved = await waitPreJson(page, 'cb-store-output', (v) => v.local?.value === 'kept value');
  expect(saved.memory.value).toBe('kept value');
  expect(saved.session.value).toBe('kept value');
  expect(saved.memory.count).toBe(1);
  expect(typeof saved.local_modified_timestamp).toBe('number');

  await page.reload();
  await waitForPage(page, diag);
  const after = await waitPreJson(page, 'cb-store-output', (v) => v.local?.value === 'kept value');
  expect(after.memory, 'memory store resets on reload').toBeNull();
  expect(after.session.value, 'session store survives reload').toBe('kept value');

  await byId(page, 'cb-store-clear').click();
  await waitPreJson(page, 'cb-store-output', (v) => v.local === null);
  await page.reload();
  await waitForPage(page, diag);
  const cleared = await waitPreJson(page, 'cb-store-output', (v) => v.session?.value === 'kept value');
  expect(cleared.local, 'clear_data removed the local store').toBeNull();
});

const SERIALIZED: [string, string, unknown][] = [
  ['String', 'String', 'héllo wörld ✓'],
  ['Int64', 'Int64', 42],
  ['Int64 (> 2^53)', 'Int64 (> 2^53)', 2 ** 60],
  ['Float64', 'Float64', 3.14159],
  ['Bool', 'Bool', true],
  ['nothing', 'nothing', null],
  ['Vector{Int}', 'Vector{Int}', [1, 2, 3]],
  ['Vector of vectors', 'Vector of vectors', [[1, 2], [3, 4]]],
  ['Tuple', 'Tuple', [1, 'two', 3.0]],
  ['NamedTuple', 'NamedTuple', { a: 1, b: 'two', c: [3] }],
  ['Dict{String,Any}', 'Dict{String,Any}', { a: 1, nested: { b: [true, false] } }],
  ['Symbol', 'Symbol', 'a_symbol'],
  ['Date', 'Date', '2024-02-29'],
  // JSON3 writes DateTime with a fractional second.
  ['DateTime', 'DateTime', '2024-02-29T13:45:30.0'],
  ['UnitRange', 'UnitRange', [1, 2, 3, 4, 5]],
  ['Vector with nothing', 'Vector with nothing', [1, null, 3]],
];

test('return value serialization reaches the browser unchanged', async ({ page }) => {
  for (const [label, type, value] of SERIALIZED) {
    if (label !== 'String') await chooseDropdown(page, 'cb-types-select', label);
    const got = await waitPreJson(page, 'cb-types-output', (v) => v.julia_type === type);
    expect(got.value, `${type} as seen by JSON.stringify`).toEqual(value);
  }
  // JavaScript numbers cannot hold 2^60 exactly, but the server must send the exact digits.
  const [response] = await Promise.all([
    page.waitForResponse((r) => r.url().includes('/_dash-update-component') && (r.request().postData() ?? '').includes('cb-types-store.data')),
    chooseDropdown(page, 'cb-types-select', 'Int64'),
  ]);
  await waitPreJson(page, 'cb-types-output', (v) => v.julia_type === 'Int64');
  await chooseDropdown(page, 'cb-types-select', 'Int64 (> 2^53)');
  const [big] = await Promise.all([
    page.waitForResponse((r) => r.url().includes('/_dash-update-component') && (r.request().postData() ?? '').includes('"bigint"')),
    chooseDropdown(page, 'cb-types-select', 'Float64').then(() => chooseDropdown(page, 'cb-types-select', 'Int64 (> 2^53)')),
  ]);
  expect(response.status()).toBe(200);
  expect(await big.text()).toContain('1152921504606846976');
});

test('components returned from callbacks', async ({ page }) => {
  const out = byId(page, 'cb-components-output');
  await expect(out.locator('.card')).toHaveCount(3);
  await sliderKeys(page, 'cb-components-n', 'End', 1);
  await expect(out.locator('.card')).toHaveCount(6);
  await expect(byId(page, 'cb-dynamic-card-6')).toContainText('Card 6');
  await expect(byId(page, 'cb-dynamic-card-6').locator('.badge')).toHaveText('dark');
  await sliderKeys(page, 'cb-components-n', 'Home', 1);
  await expect(out.locator('.card')).toHaveCount(0);
});

test('an exception in a callback is reported, and the server keeps answering', async ({ page, diag }) => {
  diag.allow('http', /^HTTP 500 POST .*\/_dash-update-component(\?|$)/, 'cb-error-btn raises on purpose');
  diag.allow('console', /Callback error updating cb-error-output\.children/, 'cb-error-btn raises on purpose');
  diag.allow('devtools', /^Callback error updating cb-error-output\.children$/, 'cb-error-btn raises on purpose');
  await byId(page, 'cb-error-btn').click();
  await expect(page.locator('.test-devtools-error-count')).toHaveText('1');
  await expect(page.locator('.dash-fe-error__title').first()).toHaveText('Callback error updating cb-error-output.children');
  const bodies = await diag.callbackErrorBodies();
  expect(bodies.length).toBe(1);
  expect(bodies[0]).toContain('Intentional error from the callbacks page (click #1)');
  // The user's frame is in the reported stack (§1.6).
  expect(bodies[0]).toMatch(/callbacks\.jl:\d+/);
  await expect(byId(page, 'cb-error-output')).toHaveText(/The error shows in the dev tools UI/);
  // Error recovery: other callbacks still work.
  await byId(page, 'cb-basic-input').fill('still alive');
  await expect(byId(page, 'cb-basic-output')).toHaveText('You typed: still alive');
  await byId(page, 'cb-error-btn').click();
  await expect(page.locator('.test-devtools-error-count')).toHaveText('2');
  diag.allow('devtools', /^Callback error updating cb-error-output\.children$/, 'second click');
});

test('navigation from a callback (dcc_location pathname output)', async ({ page, diag }) => {
  await byId(page, 'cb-nav-btn').click();
  // The second dcc_location (refresh=false) pushes the new path onto the history.
  await expect(page).toHaveURL(/\/plots\/basic$/);
  await diag.idle();
  await page.waitForTimeout(1000);
  // Whether the router's own dcc_location ("url") notices that push depends on dcc.
  // The baseline (dcc 2.10) does not re-render: the address bar shows /plots/basic
  // while the Callbacks page stays. Recorded, not asserted, so either behaviour passes.
  const header = (await page.locator('#page-content .page-header h2').textContent())?.trim();
  test.info().annotations.push({
    type: 'observed',
    description: `after callback navigation the router shows "${header}" (baseline: "Callbacks")`,
  });
  expect(['Callbacks', 'Basic charts']).toContain(header);
  // A reload at the pushed URL renders the target page.
  await page.reload();
  await waitForPage(page, diag);
  await expect(page.locator('#page-content .page-header h2')).toHaveText('Basic charts');
});

test('n_clicks_timestamp picks the most recent button', async ({ page }) => {
  await expect(byId(page, 'cb-ts-output')).toHaveText('No clicks yet');
  await byId(page, 'cb-ts-b').click();
  await expect(byId(page, 'cb-ts-output')).toHaveText(/^Second was clicked most recently \(\d+\)$/);
  await byId(page, 'cb-ts-a').click();
  await expect(byId(page, 'cb-ts-output')).toHaveText(/^First was clicked most recently \(\d+\)$/);
});
