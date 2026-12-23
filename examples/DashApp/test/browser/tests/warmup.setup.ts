// Visit every page once before the tests run. Julia compiles a page's code on its first
// render, which can take more than 20 s on a CI machine and holds up every other request.
import { test as setup, expect } from '@playwright/test';
import { ROUTES } from '../support/dash';

setup('compile every page', async ({ page }) => {
  setup.setTimeout(10 * 60_000);
  for (const route of ROUTES) {
    await page.goto(route.path);
    await expect(page.locator('#page-content .page-header h2')).toHaveText(route.header, { timeout: 120_000 });
    // The page's own callbacks compile next.
    await page.waitForLoadState('networkidle', { timeout: 120_000 });
  }
});
