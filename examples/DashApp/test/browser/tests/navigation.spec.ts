// Client-side navigation, full reloads, history, function layouts and session/local state.
import { test, expect } from '../support/fixtures';
import { ROUTES, byId, gotoRoute, markWindow, waitForPage, windowMarked } from '../support/dash';

test('sidebar links navigate client-side through every page', async ({ page, diag }) => {
  await gotoRoute(page, diag, '/');
  await markWindow(page);
  for (const route of ROUTES.slice(1).concat(ROUTES[0])) {
    await byId(page, route.nav).click();
    await expect(page).toHaveURL(new RegExp(`${route.path.replace(/\//g, '\\/')}$`));
    await expect(page.locator('#page-content .page-header h2')).toHaveText(route.header);
    await expect(page).toHaveTitle(`DashApp · ${route.path}`);
    await diag.idle();
  }
  expect(await windowMarked(page), 'dcc_link/nav navigation must not reload the page').toBe(true);
});

test('home page cards and routing-test links', async ({ page, diag }) => {
  await gotoRoute(page, diag, '/');
  await markWindow(page);
  await byId(page, 'home-link-table').click();
  await expect(page.locator('#page-content .page-header h2')).toHaveText('DataTable');
  await page.goBack();
  await waitForPage(page, diag);

  await byId(page, 'home-link-query').click();
  await expect(byId(page, 'home-greeting')).toContainText('greeting = hello world');
  // dismissable alert
  await byId(page, 'home-greeting').locator('.btn-close').click();
  await expect(byId(page, 'home-greeting')).toHaveCount(0);

  await byId(page, 'home-link-trailing').click();
  await expect(page).toHaveURL(/\/plots\/basic\/$/);
  await expect(page.locator('#page-content .page-header h2')).toHaveText('Basic charts');
  await page.goBack();
  await waitForPage(page, diag);

  await byId(page, 'home-link-404').click();
  await expect(page.locator('#not-found h1')).toHaveText('404');
  await page.goBack();
  await waitForPage(page, diag);

  await byId(page, 'home-link-tab').click();
  await expect(byId(page, 'cc-tab-upload-content')).toBeVisible();
  expect(await windowMarked(page), 'dcc_link navigation keeps the page').toBe(true);

  await page.goBack();
  await waitForPage(page, diag);
  await byId(page, 'home-link-reload').click(); // html_a: full page load
  await waitForPage(page, diag);
  await expect(page.locator('#page-content .page-header h2')).toHaveText('Callbacks');
  expect(await windowMarked(page), 'html_a performs a full reload').toBe(false);
});

test('back and forward restore pages', async ({ page, diag }) => {
  await gotoRoute(page, diag, '/html');
  await byId(page, 'nav-table').click();
  await expect(page.locator('#page-content .page-header h2')).toHaveText('DataTable');
  await byId(page, 'nav-bootstrap').click();
  await expect(page.locator('#page-content .page-header h2')).toHaveText('Dash Bootstrap Components');
  await page.goBack();
  await expect(page.locator('#page-content .page-header h2')).toHaveText('DataTable');
  await page.goBack();
  await expect(page.locator('#page-content .page-header h2')).toHaveText('HTML components');
  await page.goForward();
  await expect(page.locator('#page-content .page-header h2')).toHaveText('DataTable');
  await diag.idle();
});

test('brand link and breadcrumb Home link go home', async ({ page, diag }) => {
  await gotoRoute(page, diag, '/core');
  await byId(page, 'breadcrumb').getByRole('link', { name: 'Home' }).click();
  await expect(page.locator('#page-content .page-header h2')).toHaveText(ROUTES[0].header);
  await byId(page, 'nav-core').click();
  await expect(page.locator('#page-content .page-header h2')).toHaveText('Dash Core Components');
  await byId(page, 'brand-link').click();
  await waitForPage(page, diag);
  await expect(page.locator('#page-content .page-header h2')).toHaveText(ROUTES[0].header);
});

test('function layout is re-evaluated on reload; session counter survives reloads', async ({ page, diag }) => {
  await gotoRoute(page, diag, '/');
  const first = await byId(page, 'layout-generated-at').textContent();
  await expect(byId(page, 'session-visits-display')).toHaveText('1');
  await byId(page, 'nav-html').click();
  await expect(byId(page, 'session-visits-display')).toHaveText('2');
  await page.waitForTimeout(1100); // the timestamp has millisecond resolution; make sure it moves
  await page.reload();
  await waitForPage(page, diag);
  await expect(byId(page, 'session-visits-display')).toHaveText('3');
  const second = await byId(page, 'layout-generated-at').textContent();
  expect(second, 'app.layout is a function, so a reload regenerates it').not.toBe(first);

  // A new browser context has a fresh sessionStorage.
  const other = await page.context().browser()!.newContext();
  const p2 = await other.newPage();
  await p2.goto('/');
  await expect(p2.locator('#session-visits-display')).toHaveText('1');
  await other.close();
});

test('theme switch swaps the stylesheet and persists across reloads', async ({ page, diag }) => {
  await gotoRoute(page, diag, '/bootstrap');
  const link = byId(page, 'theme-link');
  await expect(link).toHaveAttribute('href', /bootstrap@5\.\d+\.\d+\/dist\/css\/bootstrap\.min\.css$/);
  const select = byId(page, 'theme-select');
  const darkly = await select.locator('option', { hasText: /^Darkly$/ }).getAttribute('value');
  expect(darkly).toMatch(/darkly/i);
  await select.selectOption({ label: 'Darkly' });
  await expect(link).toHaveAttribute('href', darkly!);
  // Darkly's body background is dark once the CDN stylesheet has loaded.
  await expect
    .poll(() => page.evaluate(() => getComputedStyle(document.body).backgroundColor))
    .toBe('rgb(34, 34, 34)');
  await page.reload();
  await waitForPage(page, diag);
  await expect(byId(page, 'theme-select')).toHaveValue(darkly!);
  await expect(byId(page, 'theme-link')).toHaveAttribute('href', darkly!);
  // Switch back so the stored value is exercised both ways.
  await byId(page, 'theme-select').selectOption({ label: 'Bootstrap' });
  await expect(byId(page, 'theme-link')).toHaveAttribute('href', /bootstrap@5/);
  await page.reload();
  await waitForPage(page, diag);
  await expect(byId(page, 'theme-link')).toHaveAttribute('href', /bootstrap@5/);
});
