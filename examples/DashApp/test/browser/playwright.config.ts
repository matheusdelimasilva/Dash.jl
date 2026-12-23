import { defineConfig, devices } from '@playwright/test';
import { BASE_URL, DASH_DEBUG, HOST, PORT, REPO_ROOT } from './support/env';

// Development only: REUSE_SERVER=true attaches to a server already listening on PORT
// instead of starting one. The default never attaches, so the suite fails rather than
// test a server it did not start.
const REUSE = process.env.REUSE_SERVER === 'true';

// Precompiling a fresh checkout can take minutes.
const SERVER_TIMEOUT = Number(process.env.SERVER_TIMEOUT_MS || 15 * 60 * 1000);

// Environment passed to the Julia server; DASHAPP_STRICT is inherited from the caller.
const serverEnv: Record<string, string> = {
  ...(process.env as Record<string, string>),
  HOST,
  DASH_DEBUG: DASH_DEBUG ? 'true' : 'false',
  JULIA_NUM_THREADS: process.env.JULIA_NUM_THREADS || '1',
};

export default defineConfig({
  testDir: './tests',
  outputDir: './test-results',
  timeout: 90_000,
  expect: { timeout: 20_000 },
  fullyParallel: true,
  forbidOnly: !!process.env.CI,
  // One retry, so an external CDN hiccup is rerun. A test that passes only on retry
  // is reported as "flaky" in the summary, never as a plain pass.
  retries: Number(process.env.RETRIES ?? 1),
  workers: Number(process.env.WORKERS || 3),
  reporter: [
    ['list'],
    ['html', { outputFolder: 'reports/html', open: 'never' }],
    ['json', { outputFile: 'reports/results.json' }],
  ],
  use: {
    baseURL: BASE_URL,
    trace: 'retain-on-failure',
    screenshot: 'only-on-failure',
    video: 'off',
    actionTimeout: 15_000,
    navigationTimeout: 60_000,
  },
  projects: [
    { name: 'warmup', testMatch: /warmup\.setup\.ts/ },
    {
      name: 'desktop',
      dependencies: ['warmup'],
      use: { ...devices['Desktop Chrome'], viewport: { width: 1400, height: 900 } },
    },
  ],
  webServer: [
    {
      // The checkout under test, unchanged.
      command: `julia --project=. run.jl`,
      cwd: REPO_ROOT,
      url: `${BASE_URL}/_dash-layout`,
      env: { ...serverEnv, PORT: String(PORT) },
      timeout: SERVER_TIMEOUT,
      // Never attach to a server this run did not start: fail if the port is taken.
      reuseExistingServer: REUSE,
      stdout: 'pipe',
      stderr: 'pipe',
      gracefulShutdown: { signal: 'SIGTERM', timeout: 5_000 },
    },
  ],
});
