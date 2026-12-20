# Known issues in the baseline (Dash.jl 1.5.1)

Found while building and auditing this app. Each one has a `known_issue` check in
`test/test_known_issues.jl` or `test/test_context_cleanup.jl`. By default the checks are reported
at the end of the test run and do not fail it; run with `DASHAPP_STRICT=true` to require the
fixes.

## 1. Callback arguments are type-promoted together

`make_args` in `src/handler/processors/callback.jl` builds the argument list with
`vcat(input_values, state_values)`. `vcat` promotes to a common element type, so an `Int` input
next to a `Bool` state turns the state into `1`:

```julia
callback!(app, Output("collapse", "is_open"), Input("btn", "n_clicks"), State("collapse", "is_open")) do n, is_open
    !is_open   # MethodError: no method matching !(::Int64)
end
```

This is the standard DBC toggle pattern (collapse, offcanvas, fade, sidebar). It also turns
`Int` values into `Float64` when they are mixed with a `Float64`. In the app it shows up as
"Callback error updating ..." on the collapse/fade/offcanvas toggles on `/bootstrap` and on the
small-screen sidebar toggle. A fix is to build a `Vector{Any}`.

## 2. Assets other than .js/.css/.map have no Content-Type

`mime_by_path` in `src/handler/misc.jl` only knows `.js`, `.css` and `.map`. Other files get
whatever HTTP.jl sniffs from their bytes. PNG and JPEG are detected, but SVG is served as
`text/plain`, and browsers refuse to render it in an `<img>`. See the SVG next to the PNG on
`/html`. The app uses PNG images elsewhere for this reason.

## 3. `Dash.TableFormat.money` throws

`money(decimals)` in `src/components_utils/table_format.jl` uses `Symbol.yes` instead of
`DSymbol.yes`, so it throws `type DataType has no field yes`. `/table` builds the same format
with `Format(...)` and shows the error in a badge.

## 4. Stale callback context persists after `PreventUpdate` or callback errors

The baseline pops the task's context only when the callback returns normally. After
`PreventUpdate()` (204) or an ordinary exception (500), `callback_context()` still
exposes the previous request's data outside the callback. A later successful callback
on that task sees its own inputs, then exposes the stale context again when it returns.

[The regression test](test/test_context_cleanup.jl) calls `make_handler` on an isolated
Julia task and checks the HTTP responses independently of context cleanup.

## Not Dash.jl, but worth knowing

- **Vendored DashBootstrapComponents.jl 0.13.0** needs DashBase 0.1, while Dash.jl 1.5.1 needs
  DashBase 1, so it can't be installed with this Dash.jl. The app uses the registered
  DashBootstrapComponents.jl 1.4.1 (Bootstrap 5.2.3).
- **Plots.jl figures** convert natively only when `PlotlyBase` and `PlotlyKaleido` are loadable
  from the active environment: Plots.jl loads its plotly integration lazily. Without them,
  DashBase's Plots extension throws. `figure_formats.jl` falls back to `Plots.plotly_series`.
- **PlotlyBase `Subplots(subplot_titles = M)`** reads the title matrix column-major but lays out
  subplots row-major. `plots_interactive.jl` passes `permutedims(M)`.
- **Newer plotly.js on the original Dash.jl** (for example 4.3.1 with `DASHAPP_PLOTLYJS=vendor`):
  - 3.0 dropped string titles (`title = "..."`, use `title.text`) and `titlefont`. See
    "Legacy string title" on `/plots/formats`.
  - 4.0 removed `scattermapbox`, `choroplethmapbox`, `densitymapbox` and the `mapbox`
    subplot. On `/plots/maps` they render as empty axes, and the `scattermap` (MapLibre) card
    shows the replacement.
  - 4.0 dropped MathJax v2, which matters for `dcc_graph(mathjax = true)`.
- **dcc 2.10** (bundled with Dash.jl 1.5.1) has no `dcc_loading(delay_show=...)` and doesn't
  accept components as dropdown option labels.

## Fork verification

On 2026-12-20, the strict DashApp suite passed 486/486 assertions on DashNext.jl
1.6.0-DEV. All seven checks for the four defects reported fixed. Chromium also
verified the sidebar, collapse, fade, offcanvas and SVG display.

The fork also translates the app's legacy mapbox traces and string titles for
Plotly.js 4.3.1 when constructing graphs and returning figures from callbacks.
Both paths produced matching JSON for the tile map, density map and legacy title.
