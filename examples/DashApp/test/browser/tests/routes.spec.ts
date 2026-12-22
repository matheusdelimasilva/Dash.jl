// Every route renders, 404 works, graph counts, visible
// traces, no dev tools errors on load and no unexpected console errors.
import { test, expect, readDevtools } from '../support/fixtures';
import { ROUTES, GRAPH_COUNTS, byId, gotoRoute, graphs, plotlyVersion } from '../support/dash';
import { DASH_DEBUG } from '../support/env';

// Graphs that are empty on purpose.
function expectedEmpty(id: string): string | null {
  if (id === 'ff-static-empty') return 'the "empty" figure format is an empty figure by design';
  if (id === 'pi-live') return 'the streaming graph starts with an empty trace until Start is pressed';
  return null;
}

for (const route of ROUTES) {
  test(`route ${route.path} renders its header, breadcrumb and nav state`, async ({ page, diag }) => {
    await gotoRoute(page, diag, route.path);
    await expect(page.locator('#page-content .page-header h2')).toHaveText(route.header);
    await expect(page.locator('#not-found')).toHaveCount(0);
    await expect(page).toHaveTitle(`DashApp · ${route.path}`);
    await expect(byId(page, route.nav)).toHaveClass(/\bactive\b/);
    await expect(page.locator('#sidebar-collapse a.nav-link.active')).toHaveCount(1);
    await expect(byId(page, 'breadcrumb').locator('li')).toHaveText([...route.crumbs]);
    if (DASH_DEBUG) {
      const dt = await readDevtools(page);
      expect(dt.present, 'dev tools UI is shown with DASH_DEBUG=true').toBe(true);
    }

    const expected = GRAPH_COUNTS[route.path] ?? 0;
    if (expected) {
      // Wait for every graph to be drawn before counting.
      await expect(page.locator('.js-plotly-plot .main-svg').first()).toBeVisible();
      await expect.poll(async () => (await graphs(page)).filter((g) => g.rendered).length).toBe(expected);
    }
    const info = await graphs(page);
    expect(info.length, `graphs on ${route.path}`).toBe(expected);
    const plotly = expected ? await plotlyVersion(page) : null;
    for (const g of info) {
      const why = expectedEmpty(g.id);
      if (why) {
        test.info().annotations.push({ type: 'expected-empty-graph', description: `${g.id}: ${why}` });
        expect(g.visible, `${g.id} is expected to have no visible traces: ${why}`).toBe(0);
      } else {
        expect(g.visible, `${g.id} has visible traces (${g.types.join(',')})`).toBeGreaterThan(0);
      }
    }
    await test.info().attach('graphs.json', { body: JSON.stringify({ plotly, info }, null, 2), contentType: 'application/json' });
    await test.info().attach(`page${route.path.replace(/\//g, '_') || '_home'}.png`, {
      body: await page.screenshot({ fullPage: false }),
      contentType: 'image/png',
    });
  });
}

for (const path of ['/does/not/exist', '/plots', '/plots/basic/extra', '/CALLBACKS']) {
  test(`unknown path ${path} renders the 404 page`, async ({ page, diag }) => {
    await gotoRoute(page, diag, path);
    await expect(page.locator('#not-found h1')).toHaveText('404');
    await expect(page.locator('#not-found code')).toHaveText(path);
    await expect(byId(page, 'breadcrumb').locator('li')).toHaveText(['Home', 'Not found']);
    await expect(page.locator('#sidebar-collapse a.nav-link.active')).toHaveCount(0);
    await page.locator('#not-found-home').click();
    await expect(page.locator('#page-content .page-header h2')).toHaveText(ROUTES[0].header);
    await expect(page).toHaveURL(/\/$/);
  });
}

test('trailing slash and query strings route to the page', async ({ page, diag }) => {
  await gotoRoute(page, diag, '/plots/basic/');
  await expect(page.locator('#page-content .page-header h2')).toHaveText('Basic charts');
  await gotoRoute(page, diag, '/?greeting=hello%20world');
  await expect(byId(page, 'home-greeting')).toContainText('Query string parsed: greeting = hello world');
  await gotoRoute(page, diag, '/core?tab=upload');
  await expect(byId(page, 'cc-tab-upload-content')).toBeVisible();
});

test('home page: build info, page cards and plotly.js probe', async ({ page, diag }) => {
  await gotoRoute(page, diag, '/');
  const versions = byId(page, 'home-versions');
  for (const label of ['Julia', 'Dash.jl', 'DashBootstrapComponents.jl', 'PlotlyJS.jl', 'PlotlyBase.jl', 'Plots.jl'])
    await expect(versions.locator('th', { hasText: new RegExp(`^${label.replace('.', '\\.')}$`) })).toHaveCount(1);
  // One card per page except home, each linking to its route.
  for (const route of ROUTES.slice(1)) {
    const id = `home-link-${route.path.slice(1).replace(/\//g, '-')}`;
    await expect(byId(page, id)).toHaveAttribute('href', route.path);
  }
  // A fresh home visit has no graph, so plotly.js is not loaded by the bundled dcc.
  const probe = byId(page, 'home-plotlyjs-version');
  await expect(probe).not.toHaveText('…', { timeout: 20_000 });
  const fresh = (await probe.textContent())!.trim();
  test.info().annotations.push({ type: 'plotly-on-fresh-home', description: fresh });
  expect(fresh).toMatch(/^(\d+\.\d+\.\d+|not loaded yet \(no graph on this page\))$/);

  // After visiting a graph page in the same SPA session, the probe shows the loaded version.
  await byId(page, 'nav-plots-basic').click();
  await expect(page.locator('#pb-scatter .main-svg').first()).toBeVisible();
  const loaded = await plotlyVersion(page);
  expect(loaded).toMatch(/^\d+\.\d+\.\d+/);
  await byId(page, 'nav-home').click();
  await expect(byId(page, 'home-plotlyjs-version')).toHaveText(loaded!);
});
