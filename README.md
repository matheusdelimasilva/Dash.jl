# Dash for Julia (Modernized Dash 4.5.2 Fork)

[![GitHub](https://img.shields.io/github/license/matheusdelimasilva/Dash.jl.svg?color=dark-green)](https://github.com/matheusdelimasilva/Dash.jl/blob/modernization/LICENSE)

#### Create modern, interactive analytical web applications in Julia

Built on top of **Dash 4.5.2** (renderer `3.5.5`), **React 18.3.1**, **Plotly.js 4.3.1**, and **HTTP.jl**, this modernized fork of `plotly/Dash.jl` brings Dash 3/4 capabilities to Julia while staying drop-in compatible with existing Dash.jl 1.5 apps.

Moving from upstream `Dash.jl` 1.5? Read the **[Transition Manual](TRANSITION_MANUAL.md)** for a full migration guide, before/after examples, MCP testing instructions, and known differences from Python Dash 4.5.2.

## Installation

> **Important:** This fork is distributed **by repository URL, not the Julia General registry**, because it keeps the original `Dash` package name and UUID (`1b08a953-4be3-4667-9a23-3db579824955`).

Install directly from GitHub (the default branch is `modernization`):

```julia
using Pkg
Pkg.add(url = "https://github.com/matheusdelimasilva/Dash.jl")
```

**Companion packages:**
- **AG Grid (`DashAgGrid.jl`):** The modern replacement for `dash_datatable` (bundling `dash-ag-grid` 31.3.1) lives at <https://github.com/matheusdelimasilva/DashAgGrid.jl> and installs the same way:

  ```julia
  Pkg.add(url = "https://github.com/matheusdelimasilva/DashAgGrid.jl")
  ```

- **Bootstrap Components (`DashBootstrapComponents.jl`):** The registered `DashBootstrapComponents` **1.4.1** package keeps working unchanged because it depends on `Dash` by UUID:

  ```julia
  Pkg.add("DashBootstrapComponents")
  ```

## See it running

The **[showcase app](examples/showcase/)** is the quickest way to find out what is new. Every page is a working demo, and "How to build this" under each one shows the code behind it.

[![Showcase overview page](examples/showcase/screenshot.jpg)](examples/showcase/)

```sh
git clone https://github.com/matheusdelimasilva/Dash.jl && cd Dash.jl
julia --project=examples/showcase -e 'using Pkg; Pkg.instantiate()'
julia -t auto --project=examples/showcase examples/showcase/run.jl    # http://127.0.0.1:8060
```

Needs Julia 1.11 or later.

## Highlights in `1.6.0-DEV`

- **Up-to-date front end:** Dash 4.5.2, React 18.3.1, Plotly.js 4.3.1 (with automatic copy-on-write translation of legacy `*mapbox` traces, `layout.mapbox`, and string titles), plus new `dcc_*` component props (`dcc_dropdown` component labels/`debounce`/`search_order`, `dcc_loading` delays/`target_components`/`custom_spinner`, `dcc_upload` folder uploads, `dcc_button`, slider tooltip templates).
- **Modern callbacks:** `Patch()` partial updates, `set_props`, no-output callbacks, `allow_duplicate`, `running`, per-callback and app-level `on_error`, grouped/named `callback!(app; outputs = ..., inputs = ..., state = ...)`, richer `callback_context()` (`triggered_id`, `args_grouping`, `outputs_grouping`, request headers/cookies/path/args/origin/remote), and pattern-matching improvements (`MATCH` in inputs without `MATCH` in outputs, `partial_pattern`, `allow_optional`).
- **Async, background, streaming & WebSocket callbacks:** concurrent `Threads.@spawn` execution, in-process `TaskBackgroundCallbackManager` (`background = true`, `progress`, `cancel`, `cache`/`cache_by`), incremental NDJSON streaming (`stream = true`), and bidirectional WebSocket callbacks (`websocket = true`, `ws_set_prop`, `ws_get_prop`).
- **Multi-page apps (`Pages`):** opt-in `dash(use_pages = true)`, `register_page!`, path templates (`/report/<id>`), query kwargs, `redirect_from`, per-page titles/social meta tags, custom 404, `page_container()`, `page_registry(app)`, `validation_layout`, and vector `app.layout` — coexisting with legacy manual `dcc_location` routers.
- **Server, plugins & tooling:** `Dash.Hooks` plugin system, `health_endpoint`, `api_endpoint`, `remount`, request gzip compression (`compress_payload`), `hidden` callbacks, social meta tags, inline IJulia/Pluto notebooks (`jupyter_display`), and a built-in Streamable HTTP **MCP server** (`dash(mcp_enabled = true)` / `enable_mcp!`).

Run apps with multiple Julia threads (`julia -t 2` or `julia -t auto`) whenever you use CPU-bound, background, streaming, or WebSocket callbacks so long computations never stall HTTP responses.

## Usage

### Basic application

```julia
using Dash

app = dash(external_stylesheets = ["https://codepen.io/chriddyp/pen/bWLwgP.css"])

app.layout = html_div() do
    html_h1("Hello Dash"),
    html_div("Dash.jl: Julia interface for Dash"),
    dcc_graph(
        id = "example-graph",
        figure = (
            data = [
                (x = [1, 2, 3], y = [4, 1, 2], type = "bar", name = "SF"),
                (x = [1, 2, 3], y = [2, 4, 5], type = "bar", name = "Montréal"),
            ],
            layout = (title = (text = "Dash Data Visualization",),),
        ),
    )
end

run_server(app)
```

Then open `http://127.0.0.1:8050` in your browser.

### Basic Callback

```julia
using Dash

app = dash(external_stylesheets = ["https://codepen.io/chriddyp/pen/bWLwgP.css"])

app.layout = html_div() do
    dcc_input(id = "my-id", value = "initial value", type = "text"),
    html_div(id = "my-div")
end

callback!(app, Output("my-div", "children"), Input("my-id", "value")) do input_value
    "You've entered $(input_value)"
end

run_server(app)
```

- Register interactivity with `callback!`.
- Dependencies can be passed flat (`Output(...), Input(...), State(...)`), as vectors, or grouped by name (`callback!(app; outputs = ..., inputs = ..., state = ...)`).
- No-output callbacks (`callback!(app, Input(...))`) are supported for side effects and `set_props`.

### States and Multiple Outputs

```julia
using Dash

app = dash(external_stylesheets = ["https://codepen.io/chriddyp/pen/bWLwgP.css"])

app.layout = html_div() do
    dcc_input(id = "my-id", value = "initial value", type = "text"),
    html_div(id = "my-div"),
    html_div(id = "my-div2")
end

callback!(
    app,
    Output("my-div", "children"),
    Output("my-div2", "children"),
    Input("my-id", "value"),
    State("my-id", "type"),
) do input_value, state_value
    return (
        "You've entered $(input_value) in input with type $(state_value)",
        "You've entered $(input_value)",
    )
end

run_server(app)
```

### Modern Callback Features (`Patch`, `set_props`, `allow_duplicate`, `running`)

```julia
using Dash

app = dash()
app.layout = html_div([
    html_button("Add", id = "add", n_clicks = 0),
    html_button("Clear", id = "clear", n_clicks = 0),
    html_p(id = "status"),
    html_ul(Any[], id = "items"),
])

callback!(
    app,
    Output("items", "children"),
    Input("add", "n_clicks");
    prevent_initial_call = true,
    running = [(Output("add", "disabled"), true, false)],
) do n
    p = Patch()
    push!(p, html_li("Item #$(n)"))
    set_props("status", (children = "Added item #$(n)",))
    return p
end

callback!(
    app,
    Output("items", "children"; allow_duplicate = true),
    Input("clear", "n_clicks");
    prevent_initial_call = true,
) do _
    set_props("status", (children = "Cleared",))
    return Any[]
end

run_server(app)
```

## Examples

See [`examples/README.md`](examples/README.md) for instructions to run:
- **[`examples/showcase/`](examples/showcase/)** — the new features as working demos, for people coming from Dash.jl 1.5. Start here.
- **[`examples/DashApp/`](examples/DashApp/)** — 11-page legacy Dash.jl 1.5 compatibility app (manual router and opt-in Pages mode) with HTTP and Playwright tests.
- **[`examples/parity/parity.jl`](examples/parity/parity.jl)** — compact feature demo exercising Pages, `Patch`, `set_props`, `allow_duplicate`, `running`, `on_error`, clientside `Patch`/`set_props`, and new Dash 4 component props.

## Comparison with Python Dash Syntax

### Component naming

- Python:

```python
from dash import dcc, html, dash_table

html.Div
dcc.Graph
dash_table.DataTable
```

- Dash.jl:

```julia
using Dash

html_div
dcc_graph
dash_datatable
```

### Component creation

Components accept the same keyword arguments as Python (`html_div(id = "my-id", children = "Simple text")`). Components with `children` also support positional children (`html_div("Simple text", id = "my-id")`) and `do`-block syntax:

```julia
html_div(id = "outer-div") do
    html_h1("Welcome"),
    html_div(id = "inner-div") do
        #= inner content =#
    end
end
```

### Callbacks

- Python:

```python
@app.callback(
    Output("output", "children"),
    Input("submit-button", "n_clicks"),
    State("state-1", "value"),
    State("state-2", "value"),
)
def update_output(n_clicks, state1, state2):
    ...
```

- Dash.jl:

```julia
callback!(
    app,
    Output("output", "children"),
    Input("submit-button", "n_clicks"),
    State("state-1", "value"),
    State("state-2", "value"),
) do n_clicks, state1, state2
    # logic
end
```

### JSON

Dash.jl uses [JSON3.jl](https://github.com/quinnj/JSON3.jl) for JSON serialization/deserialization:
- `Vector`s and `Tuple`s serialize to JSON arrays
- `Dict`s and `NamedTuple`s serialize to JSON objects

## Other Resources

- [Transition Manual](TRANSITION_MANUAL.md)
- [Dash for Julia User Guide](https://dash.plotly.com/julia)
- [Plotly Community Forum — Dash for Julia](https://community.plotly.com/c/plotly-r-matlab-julia-net/julia/23)
- [Julia Discourse — `#dash`](https://discourse.julialang.org/tag/dash)
