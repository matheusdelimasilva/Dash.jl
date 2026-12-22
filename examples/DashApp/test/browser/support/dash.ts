import { expect, type Locator, type Page } from '@playwright/test';
import type { Diagnostics } from './fixtures';

/** The 11 routes and their page headers (src/router.jl). */
export const ROUTES = [
  { path: '/', header: 'Dash.jl compatibility test bench', nav: 'nav-home', crumbs: ['Home'] },
  { path: '/plots/basic', header: 'Basic charts', nav: 'nav-plots-basic', crumbs: ['Home', 'Plotly', 'Basic charts'] },
  {
    path: '/plots/scientific',
    header: 'Scientific & specialised charts',
    nav: 'nav-plots-scientific',
    crumbs: ['Home', 'Plotly', 'Scientific charts'],
  },
  { path: '/plots/maps', header: 'Maps', nav: 'nav-plots-maps', crumbs: ['Home', 'Plotly', 'Maps'] },
  {
    path: '/plots/interactive',
    header: 'Interactive graphs',
    nav: 'nav-plots-interactive',
    crumbs: ['Home', 'Plotly', 'Interactive graphs'],
  },
  {
    path: '/plots/formats',
    header: 'Figure formats',
    nav: 'nav-plots-formats',
    crumbs: ['Home', 'Plotly', 'Figure formats'],
  },
  { path: '/callbacks', header: 'Callbacks', nav: 'nav-callbacks', crumbs: ['Home', 'Dash', 'Callbacks'] },
  { path: '/core', header: 'Dash Core Components', nav: 'nav-core', crumbs: ['Home', 'Dash', 'Core components'] },
  { path: '/table', header: 'DataTable', nav: 'nav-table', crumbs: ['Home', 'Dash', 'DataTable'] },
  {
    path: '/bootstrap',
    header: 'Dash Bootstrap Components',
    nav: 'nav-bootstrap',
    crumbs: ['Home', 'Bootstrap', 'Bootstrap components'],
  },
  { path: '/html', header: 'HTML components', nav: 'nav-html', crumbs: ['Home', 'Dash', 'HTML components'] },
] as const;

/** Graphs per page. */
export const GRAPH_COUNTS: Record<string, number> = {
  '/plots/basic': 16,
  '/plots/scientific': 21,
  '/plots/maps': 6,
  '/plots/interactive': 12,
  '/plots/formats': 13,
  '/core': 1,
  '/table': 1,
};

export const byId = (page: Page, id: string) => page.locator(`[id="${id}"]`);

/** Navigate with a full page load and wait for the routed page to render. */
export async function gotoRoute(page: Page, diag: Diagnostics, path: string) {
  await page.goto(path);
  await waitForPage(page, diag);
}

/** Wait until the router has rendered page-content and callbacks have settled. */
export async function waitForPage(page: Page, diag: Diagnostics) {
  await expect(page.locator('#page-content .page-header, #page-content #not-found').first()).toBeVisible({
    timeout: 60_000,
  });
  await diag.idle();
}

/** Text of an element, whitespace-normalised. */
export async function text(loc: Locator) {
  return ((await loc.textContent()) ?? '').replace(/\s+/g, ' ').trim();
}

/** Parse the pretty-printed JSON in an output `<pre>`. */
export async function preJson(page: Page, id: string): Promise<any> {
  const t = (await byId(page, id).textContent()) ?? '';
  return JSON.parse(t);
}

/** Wait until an output `<pre>` holds JSON satisfying `predicate`, then return it. */
export async function waitPreJson(page: Page, id: string, predicate: (v: any) => boolean, timeout = 20_000) {
  const deadline = Date.now() + timeout;
  let last: any;
  let lastText = '';
  let error = '';
  while (Date.now() < deadline) {
    try {
      lastText = (await byId(page, id).textContent({ timeout: 2_000 })) ?? '';
      last = JSON.parse(lastText);
      if (predicate(last)) return last;
      error = '';
    } catch (e) {
      error = String(e);
    }
    await page.waitForTimeout(100);
  }
  throw new Error(`${id} never satisfied the predicate within ${timeout} ms.\nLast text: ${lastText}\n${error}`);
}

export interface GraphInfo {
  id: string;
  data: number;
  visible: number;
  types: string[];
  rendered: boolean;
}

/** Per-graph trace information read from the plotly graph divs. */
export async function graphs(page: Page): Promise<GraphInfo[]> {
  return page.evaluate(() =>
    Array.from(document.querySelectorAll('.js-plotly-plot')).map((gd: any) => ({
      id: gd.closest('[id]')?.id ?? '',
      data: (gd.data || []).length,
      visible: (gd._fullData || []).filter((t: any) => t.visible !== false).length,
      types: (gd._fullData || []).map((t: any) => t.type),
      rendered: !!gd.querySelector('.main-svg'),
    })),
  );
}

export async function graphFigure(page: Page, id: string): Promise<{ data: any[]; layout: any }> {
  return byId(page, id)
    .locator('.js-plotly-plot')
    .evaluate((gd: any) => JSON.parse(JSON.stringify({ data: gd.data, layout: gd.layout })));
}

/** Wait for a graph's data to satisfy `predicate`. */
export async function waitGraph(page: Page, id: string, predicate: (fig: { data: any[]; layout: any }) => boolean) {
  await expect
    .poll(async () => {
      try {
        return predicate(await graphFigure(page, id));
      } catch {
        return false;
      }
    }, { message: `graph ${id} never matched` })
    .toBe(true);
}

export async function plotlyVersion(page: Page): Promise<string | null> {
  return page.evaluate(() => (window as any).Plotly?.version ?? null);
}

/** Open a dcc_dropdown and return its popover (search box and options). */
export async function openDropdown(page: Page, id: string) {
  const root = byId(page, id);
  if ((await root.getAttribute('aria-expanded')) !== 'true') await root.click();
  const popover = page.locator('.dash-dropdown-content');
  await expect(popover).toBeVisible();
  return popover;
}

/** Pick a dcc_dropdown option by its exact label. A multi dropdown stays open, so close it. */
export async function chooseDropdown(page: Page, id: string, label: string) {
  const popover = await openDropdown(page, id);
  await popover.getByRole('option').filter({ has: page.getByText(label, { exact: true }) }).click();
  if (await popover.isVisible()) await page.keyboard.press('Escape');
  await expect(popover).toBeHidden();
  await expect(byId(page, id)).toContainText(label);
}

/** Move a dcc_slider handle with the keyboard. */
export async function sliderKeys(page: Page, id: string, key: string, times: number, handle = 0) {
  const h = byId(page, id).getByRole('slider').nth(handle);
  await h.focus();
  for (let i = 0; i < times; i++) await page.keyboard.press(key);
}

/** Set a flag on window; it disappears on a full page load. */
export async function markWindow(page: Page) {
  await page.evaluate(() => ((window as any).__browserTestMarker = 'kept'));
}
export async function windowMarked(page: Page) {
  return page.evaluate(() => (window as any).__browserTestMarker === 'kept');
}

/** Screen position of a plotly point, for real mouse clicks and hovers. */
export async function pointPosition(page: Page, graphId: string, trace: number, point: number) {
  const gd = byId(page, graphId).locator('.js-plotly-plot');
  await gd.scrollIntoViewIfNeeded();
  return gd.evaluate(
      (gd: any, [t, p]) => {
        const fl = gd._fullLayout;
        const trace = gd._fullData[t];
        const xa = fl[(trace.xaxis || 'x').replace('x', 'xaxis')];
        const ya = fl[(trace.yaxis || 'y').replace('y', 'yaxis')];
        const x = gd.data[t].x[p];
        const y = gd.data[t].y[p];
        const r = gd.getBoundingClientRect();
        return { x: r.left + xa._offset + xa.l2p(xa.d2l(x)), y: r.top + ya._offset + ya.l2p(ya.d2l(y)) };
      },
      [trace, point],
    );
}
