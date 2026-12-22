import { test as base, expect, type Page, type TestInfo } from '@playwright/test';
import { isAppUrl } from './env';
import { KNOWN_CONSOLE_ERRORS } from './known-console';

export interface ConsoleEntry {
  type: string;
  text: string;
  url: string;
  route: string;
}
export interface RequestEntry {
  url: string;
  method: string;
  status?: number;
  error?: string;
  external: boolean;
  body?: string;
}
export interface Allowance {
  kind: 'console' | 'devtools' | 'http' | 'pageerror';
  pattern: RegExp;
  reason: string;
  used?: number;
}

/** Collects everything the browser reports while a test runs. */
export class Diagnostics {
  console: ConsoleEntry[] = [];
  warnings: ConsoleEntry[] = [];
  pageErrors: { message: string; route: string }[] = [];
  failedRequests: RequestEntry[] = [];
  badResponses: RequestEntry[] = [];
  callbackResponses: RequestEntry[] = [];
  allowances: Allowance[] = [];
  pendingCallbacks = 0;
  lastCallbackActivity = Date.now();
  private stopped = false;
  private bodyReads: Promise<void>[] = [];

  constructor(readonly page: Page) {
    const route = () => {
      try {
        return new URL(page.url()).pathname;
      } catch {
        return '';
      }
    };
    page.on('console', (m) => {
      if (this.stopped) return;
      const entry = { type: m.type(), text: m.text(), url: m.location()?.url ?? '', route: route() };
      if (m.type() === 'error') this.console.push(entry);
      else if (m.type() === 'warning') this.warnings.push(entry);
    });
    page.on('pageerror', (e) => {
      if (!this.stopped) this.pageErrors.push({ message: `${e.name}: ${e.message}`, route: route() });
    });
    page.on('request', (r) => {
      if (r.url().includes('/_dash-update-component')) {
        this.pendingCallbacks++;
        this.lastCallbackActivity = Date.now();
      }
    });
    const settle = (url: string) => {
      if (url.includes('/_dash-update-component')) {
        this.pendingCallbacks = Math.max(0, this.pendingCallbacks - 1);
        this.lastCallbackActivity = Date.now();
      }
    };
    page.on('requestfinished', (r) => settle(r.url()));
    page.on('requestfailed', (r) => {
      settle(r.url());
      if (this.stopped) return;
      this.failedRequests.push({
        url: r.url(),
        method: r.method(),
        error: r.failure()?.errorText ?? 'unknown',
        external: !isAppUrl(r.url()),
      });
    });
    page.on('response', (res) => {
      if (this.stopped) return;
      const url = res.url();
      const entry: RequestEntry = {
        url,
        method: res.request().method(),
        status: res.status(),
        external: !isAppUrl(url),
      };
      if (url.includes('/_dash-update-component')) {
        this.callbackResponses.push(entry);
        if (res.status() >= 500) {
          this.bodyReads.push(
            res
              .text()
              .then((t) => void (entry.body = t))
              .catch(() => undefined),
          );
        }
      }
      if (res.status() >= 400) this.badResponses.push(entry);
    });
  }

  /** Declare an error this test provokes on purpose (or a documented known issue). */
  allow(kind: Allowance['kind'], pattern: RegExp, reason: string) {
    this.allowances.push({ kind, pattern, reason, used: 0 });
  }

  /** Wait until no callback request has been in flight for `quietMs`. */
  async idle(quietMs = 300, timeoutMs = 30_000) {
    const start = Date.now();
    while (Date.now() - start < timeoutMs) {
      if (this.pendingCallbacks === 0 && Date.now() - this.lastCallbackActivity >= quietMs) return;
      await this.page.waitForTimeout(50);
    }
    throw new Error(`callbacks still in flight after ${timeoutMs} ms (${this.pendingCallbacks} pending)`);
  }

  /** Bodies of 500 responses from `/_dash-update-component` (Dash.jl's error page). */
  async callbackErrorBodies(): Promise<string[]> {
    await Promise.all(this.bodyReads);
    return this.callbackResponses.filter((r) => (r.status ?? 0) >= 500).map((r) => r.body ?? '');
  }

  stop() {
    this.stopped = true;
  }

  private allowed(kind: Allowance['kind'], text: string): boolean {
    const a = this.allowances.find((x) => x.kind === kind && x.pattern.test(text));
    if (a) a.used = (a.used ?? 0) + 1;
    return !!a;
  }

  /** Classify what was collected. */
  async evaluate(devtools: DevtoolsState | null) {
    await Promise.all(this.bodyReads);
    const unexpected: string[] = [];
    const knownUsed: string[] = [];
    for (const c of this.console) {
      const known = KNOWN_CONSOLE_ERRORS.find((k) => k.pattern.test(c.text) && (!k.url || k.url.test(c.url)));
      if (known) {
        knownUsed.push(known.name);
        continue;
      }
      // Chromium logs every failed resource once. Each one is judged by its network
      // entry below (app vs external, allowed or not), so it is not counted twice.
      if (/^Failed to load resource: /.test(c.text)) continue;
      if (this.allowed('console', c.text)) continue;
      unexpected.push(`console.error on ${c.route}: ${c.text.slice(0, 1500)}`);
    }
    for (const e of this.pageErrors) {
      if (!this.allowed('pageerror', e.message)) unexpected.push(`uncaught page error on ${e.route}: ${e.message}`);
    }
    for (const r of this.badResponses.filter((x) => !x.external)) {
      const label = `HTTP ${r.status} ${r.method} ${r.url}`;
      if (!this.allowed('http', label)) unexpected.push(label);
    }
    // Cancelled requests (navigation, page close, superseded callbacks) are not errors.
    const appFailures = this.failedRequests.filter((r) => !r.external && r.error !== 'net::ERR_ABORTED');
    for (const r of appFailures) unexpected.push(`request failed: ${r.method} ${r.url} (${r.error})`);
    if (devtools) {
      for (const title of devtools.titles.length ? devtools.titles : devtools.count ? ['(untitled error)'] : []) {
        if (!this.allowed('devtools', title)) unexpected.push(`Dash dev tools error: ${title}`);
      }
    }
    const external = [
      ...this.failedRequests.filter((r) => r.external && r.error !== 'net::ERR_ABORTED'),
      ...this.badResponses.filter((r) => r.external),
    ].map((r) => `${r.method} ${r.url} -> ${r.status ?? r.error}`);
    return { unexpected, external, knownUsed: [...new Set(knownUsed)] };
  }
}

export interface DevtoolsState {
  present: boolean;
  count: number;
  titles: string[];
}

/** Read the Dash dev tools error badge and the error titles (stable test hooks). */
export async function readDevtools(page: Page): Promise<DevtoolsState> {
  return page.evaluate(() => {
    const present = !!document.querySelector('[class*="dash-debug-menu"]');
    const badge = document.querySelector('.test-devtools-error-count');
    const count = badge ? parseInt(badge.textContent || '0', 10) || 0 : 0;
    const titles = Array.from(document.querySelectorAll('.dash-fe-error__title')).map((e) =>
      (e.textContent || '').trim(),
    );
    return { present, count, titles };
  });
}

async function attachJson(testInfo: TestInfo, name: string, data: unknown) {
  await testInfo.attach(name, { body: JSON.stringify(data, null, 2), contentType: 'application/json' });
}

export const test = base.extend<{ diag: Diagnostics }>({
  diag: [
    async ({ page }, use, testInfo) => {
      const diag = new Diagnostics(page);
      await use(diag);
      let devtools: DevtoolsState | null = null;
      try {
        if (!page.isClosed() && page.url().startsWith('http')) devtools = await readDevtools(page);
      } catch {
        devtools = null;
      }
      diag.stop();
      const result = await diag.evaluate(devtools);
      await attachJson(testInfo, 'browser-diagnostics', {
        unexpected: result.unexpected,
        external: result.external,
        knownConsoleErrors: result.knownUsed,
        allowances: diag.allowances.map((a) => ({ kind: a.kind, pattern: String(a.pattern), reason: a.reason, used: a.used })),
        console: diag.console,
        warnings: diag.warnings.map((w) => ({ ...w, text: w.text.slice(0, 300) })),
        pageErrors: diag.pageErrors,
        failedRequests: diag.failedRequests,
        badResponses: diag.badResponses,
        devtools,
      });
      if (testInfo.status !== testInfo.expectedStatus) return; // already failing: keep the first error
      if (result.unexpected.length) {
        throw new Error(`Unexpected browser errors (application):\n  - ${result.unexpected.join('\n  - ')}`);
      }
      if (result.external.length) {
        testInfo.annotations.push({ type: 'external-failure', description: result.external.join('; ') });
        throw new Error(
          `External resource failures (CDN/tiles, not the app); rerun this check:\n  - ${result.external.join('\n  - ')}`,
        );
      }
    },
    { auto: true },
  ],
});

export { expect };
