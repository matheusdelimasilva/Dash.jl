import path from 'node:path';

/** The DashApp folder (this file lives in test/browser/support). */
export const REPO_ROOT = path.resolve(__dirname, '..', '..', '..');

/** Where the main app under test listens. `run.jl` reads the same variables. */
export const HOST = process.env.HOST || '127.0.0.1';
export const PORT = Number(process.env.PORT || 18871);
export const BASE_URL = `http://${HOST}:${PORT}`;

/** `DASH_DEBUG` defaults to true here, as in `run.jl`. */
export const DASH_DEBUG = (process.env.DASH_DEBUG ?? 'true') === 'true';

/** Hosts that belong to the app. Anything else is an external resource (CDN, tiles, fonts). */
export function isAppUrl(url: string): boolean {
  try {
    const u = new URL(url);
    if (u.protocol === 'data:' || u.protocol === 'blob:' || u.protocol === 'about:') return true;
    return ['127.0.0.1', 'localhost', HOST].includes(u.hostname);
  } catch {
    return true;
  }
}
