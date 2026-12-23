# Examples

Run every command from the repository root. Each example has its own environment and
uses this checkout of Dash.jl (`[sources] Dash = {path = "../.."}`).

## showcase: what is new since 1.5

Ten pages of working demos for engineers who know Dash.jl 1.5: streaming, background jobs,
`Patch`, shared outputs, Pages, AG Grid, custom components, HTTP and MCP access, and upgrading.
Instructions are closed by default. See [showcase/README.md](showcase/README.md).

```sh
julia --project=examples/showcase -e 'using Pkg; Pkg.instantiate()'
julia -t auto --project=examples/showcase examples/showcase/run.jl    # http://127.0.0.1:8060
```

## DashApp: a backwards-compatibility test bench

An 11-page app (plots, callbacks, every `dcc_*`, `dash_datatable`, `dbc_*` and `html_*`
component) written against the old Dash.jl 1.5 API. It runs unchanged on this fork and
ships with an HTTP test suite, a Playwright browser suite and short Chromium checks. See
[DashApp/KNOWN_ISSUES.md](DashApp/KNOWN_ISSUES.md) for the checks that are reported
rather than failed unless strict mode is on.

```sh
julia --project=examples/DashApp -e 'using Pkg; Pkg.instantiate()'
julia --project=examples/DashApp examples/DashApp/run.jl          # http://127.0.0.1:8050
```

Environment variables: `HOST`, `PORT`, `DASH_DEBUG` (default `true`), `DASHAPP_PAGES=true`
(use the Dash Pages system instead of the manual router), `DASHAPP_STRICT=true` (known-issue
checks fail the tests), `DASHAPP_TEST_PORT` (default `8765`).

Tests:

```sh
DASHAPP_STRICT=true julia -t 2 --project=examples/DashApp -e 'using Pkg; Pkg.test()'
```

Browser tests (install Chromium once). The Playwright suite in `tests/` drives every route,
callback and `dcc_*` demo, fails on unexpected console errors, and starts its own server
(set `REUSE_SERVER=true PORT=8050` to use one that is already listening):

```sh
(cd examples/DashApp/test/browser && npm ci && npx playwright install chromium)
cd examples/DashApp/test/browser
npm test
npm run report                                     # HTML report of the last run
```

Quick checks against a running app:

```sh
DASHAPP_URL=http://127.0.0.1:8050 node smoke.mjs
DASHAPP_URL=http://127.0.0.1:8050 node parity.mjs
```

## parity: Dash 3/4 features in one small app

A reading-list app using Pages (`register_page!`, path variables), `Patch`, `set_props`,
`running`, `on_error`, a clientside `set_props`/`Patch`, `dcc_loading(delay_show)` and
`closeOnSelect` dropdowns.

```sh
julia --project=examples/parity -e 'using Pkg; Pkg.instantiate()'
PORT=8052 julia --project=examples/parity examples/parity/parity.jl    # default port 8052
```

`DashApp/test/browser/parity.mjs` drives this app (`DASHAPP_URL`).
