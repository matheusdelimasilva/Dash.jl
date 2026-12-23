# Dash.jl showcase

![The overview page: a pattern computed in Julia, with the list of new features below it](screenshot.jpg)

An app for engineers who know Dash.jl 1.5. Each page shows one thing that was hard or impossible
before, as a working demo. Instructions are closed by default: open **How to build this** under a
demo, or tick **Show all instructions** in the menu.

```sh
# from the repository root
julia --project=examples/showcase -e 'using Pkg; Pkg.instantiate()'    # once
julia -t auto --project=examples/showcase examples/showcase/run.jl    # http://127.0.0.1:8060
```

Use `-t auto`. With one thread the heavy demos slow down the rest. Set `HOST`, `PORT` or
`DASH_DEBUG=true` in the environment to change the defaults. Everything is served locally.

| Page | Shows |
|---|---|
| Overview | A simulation in Julia, streamed over a WebSocket callback and steered while it runs |
| Live results | The same fit as an ordinary and as a streaming callback |
| Long jobs | Background callback with progress, cancel and cache, while the page times small clicks |
| Small updates | One change to a 60,000-point chart, resent whole and with `Patch` |
| Callbacks | Shared outputs, `set_props`, `on_error`, named arguments |
| Pages and links | Path variables, per-page titles, link previews, redirects, a 404 page |
| New components | AG Grid, `clickanywhere`, dropdown options with components, `delay_show` |
| Your own components | A Julia-only widget with `MATCH`, and a React component in one file without a build |
| Scripts and AI | One function reached from the page, over HTTP and over MCP; custom routes |
| Upgrading | Old figures, what to check, installation |

## Code

- `src/pages/*.jl`: one file per page, with its layout and callbacks.
- `src/snippets.jl`: the instructions show this app's own source. Code between `# [name]` and
  `# [/name]` appears wherever a page calls `code("name")`, so it always matches what is running.
- `components/showcase_components.js`, `src/components.jl`: the two custom React components.
- `src/precompile.jl`: runs the callbacks once at install time, so first clicks are fast.
- `Project.toml` uses this checkout of Dash.jl, and downloads DashAgGrid.jl. Needs Julia 1.11 or later.

## Check it

With the app running, `node examples/showcase/test/browser.mjs` tries every demo in Chromium and fails on any
browser error. It uses Playwright from `examples/DashApp/test/browser` (install it once with
`(cd examples/DashApp/test/browser && npm ci && npx playwright install chromium)`).

The figure for 1.5 on the Long jobs page (a click waiting 2.5 s behind a 3 s callback, four threads)
was measured on 2026-12-23 against `plotly/Dash.jl` at `9f4480c`.
