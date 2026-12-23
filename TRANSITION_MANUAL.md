# Dash.jl Transition Manual (Dash 4.5.2 Fork)

A practical guide for engineers who know legacy `plotly/Dash.jl` 1.5 and are moving to this modernized fork (`matheusdelimasilva/Dash.jl`, version `1.6.0-DEV`).

---

## 1. Install and Upgrade

This fork keeps the original package name (`Dash`) and UUID (`1b08a953-4be3-4667-9a23-3db579824955`). Because it shares the `Dash` identity with upstream, it is distributed **by repository URL rather than through the General registry**. The default branch is `modernization`.

```julia
using Pkg
Pkg.add(url = "https://github.com/matheusdelimasilva/Dash.jl")
```

To also install the companion AG Grid wrapper (modern replacement for `dash_datatable`):

```julia
Pkg.add(url = "https://github.com/matheusdelimasilva/DashAgGrid.jl")
```

Existing registered packages that depend on `Dash` by UUID — including **`DashBootstrapComponents` 1.4.1** — continue to resolve and run without changes:

```julia
Pkg.add("DashBootstrapComponents") # 1.4.1 resolves against this fork by UUID
```

**Runtime upgrades included automatically:**
- **Dash 4.5.2** (renderer `3.5.5`) and updated core, HTML, and table component bundles
- **React 18.3.1** (replaces React 16)
- **Plotly.js 4.3.1** (supports `hoveranywhere`/`clickanywhere`, `scattermap`/`densitymap`/`choroplethmap`, and modern chart features)
- **New component props:** `dcc_dropdown` (component labels, `debounce`, `search_order`, `closeOnSelect`), `dcc_loading` (`delay_show`, `delay_hide`, `target_components`, `custom_spinner`, `overlay_style`), `dcc_upload` (`enable_folder_selection`), `dcc_button`, slider tooltip templates, and `dcc_graph` (`displayNotifier`).
- **AG Grid:** available in companion `DashAgGrid.jl` (`dag_aggrid`, bundling `dash-ag-grid` 31.3.1).

**Examples in the fork repository:**
- `examples/DashApp/` — an 11-page compatibility app written against legacy Dash.jl 1.5 (plots, callbacks, `dcc_*`, `dash_datatable`, `dbc_*`, `html_*`, manual router and opt-in Pages mode).
- `examples/parity/parity.jl` — a compact app demonstrating Dash 3/4 features (`use_pages`, `Patch`, `set_props`, `allow_duplicate`, `running`, `on_error`, clientside `Patch`/`set_props`, and new `dcc_*` props).

---

## 2. What Runs Unchanged

Existing Dash.jl 1.5 apps are drop-in compatible:
- `using Dash`, `dash(...)`, `html_*`, `dcc_*`, `dash_datatable`, and `DashBootstrapComponents` (`dbc_*`)
- `callback!` (positional, flat, and `do`-block forms), `Output`, `Input`, `State`, `MATCH`, `ALL`, `ALLSMALLER`, `PreventUpdate`, `no_update()`, `ClientsideFunction`, `make_handler`, `run_server`, `enable_dev_tools!`
- Manual multi-page routers built on `dcc_location(id = "url", refresh = false)`
- Existing `PlotlyJS` / `Plots` / `NamedTuple` figure constructors, including legacy `*mapbox` traces and string `layout.title` (translated automatically; see below)
- `dcc_logoutbutton` (removed in upstream Dash 3/4, kept as a compatibility wrapper over `html_form` + `html_button`)

**Bug fixes also included from 1.5:**
- `TaskContextStorage` uses scoped values: the context ends with the callback, even on exceptions, is never visible to concurrent requests, and is inherited by tasks the callback spawns.
- `TableFormat.money` fixes the `Symbol.yes` -> `DSymbol.yes` bug.
- Static assets and resources now serve proper MIME types for `.svg` (`image/svg+xml`), `.png`, `.jpg`, `.webp`, `.woff`/`.woff2`, `.wasm`, and more.
- Mixed callback argument types (e.g. `Int` input + `Bool` state) are stored in `Vector{Any}` so Julia does not silently type-promote them.

---

## 3. Behaviour Changes to Know About

### React 18.3.1
- React 18 replaces React 16.
- Upstream Dash 3/4 removed the `loading_state` prop from component props. Pure-Julia apps are unaffected, but **custom React components** (or older third-party bundles such as `dash-ag-grid` 31.2.0) that read `props.loading_state.is_loading` without guarding will throw on mount/update. Use `DashAgGrid.jl` (which ships `31.3.1`) and rebuild any custom React components against React 18.

### Plotly.js 4.3.1 and automatic legacy figure translation
Plotly.js 4 removed Mapbox traces and legacy string titles (`layout.title = "My Plot"`). Rather than breaking existing Julia figures, the fork runs `Dash.modernize_figure` copy-on-write on every `figure` property (in layouts, callback outputs, `set_props`, `running`, and `ws_set_prop`):

| Legacy figure field | Translated automatically for Plotly.js 4 |
|---|---|
| `type = "scattermapbox"` / `"densitymapbox"` / `"choroplethmapbox"` | `"scattermap"` / `"densitymap"` / `"choroplethmap"` |
| `subplot = "mapbox"` / `"mapbox2"` | `"map"` / `"map2"` |
| `layout.mapbox` / `layout.mapbox2` | `layout.map` / `layout.map2` |
| `title = "Sales"`, `titlefont = ...`, `titleside = ...` (layout, `xaxis`/`yaxis`, `legend`, `colorbar`) | `title = (text = "Sales", font = ..., side = ...)` |

Already-modern keys take precedence, the original Julia object is never mutated, and trace data arrays are not copied. You can still write modern Plotly.js 4 figures directly — they pass through untouched:

```julia
# Legacy 1.5 style — still works (translated automatically)
fig_old = (
    data = [(type = "scattermapbox", lat = [42.36], lon = [-71.06])],
    layout = (title = "Boston Map", mapbox = (style = "open-street-map", zoom = 10)),
)

# Modern Plotly.js 4 style — passed through unchanged
fig_new = (
    data = [(type = "scattermap", lat = [42.36], lon = [-71.06])],
    layout = (title = (text = "Boston Map",), map = (style = "open-street-map", zoom = 10)),
)
```

### No-output callbacks are now allowed
In Dash.jl 1.5, calling `callback!` without an `Output` threw an error. Now callbacks with only `Input` (and optional `State`) are valid and run for side effects or `set_props`:
- If `set_props` was called, the server responds `200` with `{"response":{},"multi":true,"sideUpdate":{...}}`.
- If no `set_props` were recorded, the server responds `204 No Content`.

### `?endId=` in callback URLs (and `stream_multiplexed` default)
The Dash 4.5.2 renderer reads a signed `end_id` token from `_dash-config` and appends `?endId=<token>` to `/_dash-update-component` requests (and `downlinkId` for multiplexed streaming).
- If you have reverse-proxy rules, WAF filters, or custom HTTP tests matching `/_dash-update-component` strictly without a query string, allow query parameters on that route.
- `dash(stream_multiplexed = true)` is **on by default** in this fork (Python defaults it to `false`), because Dash.jl's in-process `StreamHub` needs no external broker. In multi-process deployments behind a non-sticky load balancer, either enable sticky sessions and set a shared `DASH_SECRET_KEY`, or pass `dash(stream_multiplexed = false)`.

### `dcc_rangeslider(pushable = n)` counts steps

Dash 4's range slider keeps the handles `n` **steps** apart, not `n` value units, and refuses
any move that ends closer than that. With `step = 5`, `pushable = 10` means a minimum gap of 50.
Divide the old value by the step (`pushable = 2` here) to keep the old behaviour.

### `JSON3` dependency shapes
- Direct serialization of a dependency (`JSON3.write(Output("a", "b"; allow_duplicate = true))`) keeps the legacy `{"id":"a","property":"b"}` shape so code inspecting serialized dependencies does not break.
- `GET /_dash-dependencies` now returns the extended Dash 4.5.2 callback descriptor fields: `no_output`, `hidden`, `websocket`, `persistent`, `compress_payload`, `compress_threshold`, plus optional `stream`, `running`, `background`, and `outputs_meta`. Individual `inputs`/`state` entries add `allow_optional: true` and/or `partial: true` only when enabled.

---

## 4. What's New vs. Legacy Dash.jl

### Quick Reference

| Feature | Legacy `Dash.jl` 1.5 | Modernized `Dash.jl` 1.6 |
|---|---|---|
| **Partial updates** | Resend entire property | Return `Patch()` (`push!`, `pushfirst!`, `append!`, `insert!`, `delete!`, `remove!`, `merge!`, `reverse!`, `empty!`, `+=`/`-=`/`*=`/`/=`) — 1-based positive indices, negative from end |
| **Duplicate outputs** | Error | `Output("id", "prop"; allow_duplicate = true)` (requires `prevent_initial_call = true` or `"initial_duplicate"`) |
| **Side-effect updates** | Declare every output | `set_props("id", (prop = val,))`; no-output callbacks allowed (`callback!(app, Input(...))`) |
| **Loading/running states** | Manual callbacks | `running = [(Output("btn", "disabled"), true, false)]` on normal or background callbacks |
| **Error handling** | Unhandled 500 | `on_error = err -> ...` per callback or on `dash(on_error = ...)` / `app.on_error` |
| **Background jobs** | Blocked server | `callback!(...; background = true, progress, cancel, cache, cache_by, running)` (run Julia with `-t 2` or `-t auto` for CPU parallelism) |
| **Streaming & WebSockets** | Not available | `stream = true` (`do emit, args...`) and `websocket = true` / `dash(websocket_callbacks = true)` with `ws_set_prop` / `ws_get_prop` |
| **Named/grouped args** | Positional only | `callback!(app; outputs = (a = Output(...),), inputs = (x = Input(...),)) do args ... end` |
| **Pattern matching** | Strict `MATCH` parity | `MATCH` in inputs without `MATCH` in outputs; `partial_pattern = true`; `allow_optional = true` |
| **Context** | `triggered`, `inputs`, `states` | Also `triggered_id`, `triggered_prop_ids`, `args_grouping`, `outputs_grouping`, `headers`, `cookies`, `path`, `args`, `origin`, `remote` |
| **Clientside JS** | Basic `callback_context` | `dash_clientside.Patch`, `dash_clientside.set_props`, `callback_context.triggered_id` |
| **Multi-page apps** | Manual `dcc_location` only | Built-in Pages (`use_pages = true`, `register_page!`, `page_container()`, `page_registry(app)`, `validation_layout`, vector `app.layout`) alongside manual routers |
| **Server & plugins** | Fixed routes | `Dash.Hooks`, `health_endpoint`, `api_endpoint`, `remount`, `compress_payload`, `hidden`, MCP server, social meta tags, notebooks |

---

## 5. New Features with Runnable Examples

### 5.1 Pages and the Coexisting Manual Router

**Before (legacy manual router — still works unchanged):**

```julia
using Dash

app = dash()
app.layout = html_div([
    dcc_location(id = "url", refresh = false),
    html_div(id = "page"),
])

callback!(app, Output("page", "children"), Input("url", "pathname")) do path
    html_p("You are on $(something(path, "/"))")
end
```

**After (opt-in built-in Pages):**

```julia
using Dash

app = dash(use_pages = true, title = "Analytics", description = "Team metrics")

register_page!(app, "/"; title = "Home", layout = html_div("Welcome", id = "home-box"))

register_page!(
    app,
    "/report/summary";
    title = "Summary",
    redirect_from = ["/old-summary"], # static paths -> HTTP 301 & client redirect
    layout = html_div("Summary view", id = "summary-box"),
)

register_page!(
    app,
    "/report/<id>";
    title = (; id) -> "Report $(id)",
    description = (; id, tab = "overview") -> "Report $(id) ($(tab))",
    layout = (; id, tab = "overview") -> html_div("Report $(id) — $(tab)", id = "report-box"),
)

register_page!(
    app,
    "/404";
    not_found_404 = true,
    title = "Not Found",
    layout = html_div("Custom 404", id = "custom-404"),
)

# `app.layout` accepts a Vector of components directly; include `page_container()`.
app.layout = [
    html_nav([
        dcc_link(page["name"], href = page["relative_path"], style = (marginRight = "1rem",))
        for page in values(page_registry(app))
        if !page["not_found_404"] && isnothing(page["path_template"])
    ]),
    page_container(),
]
```

Notes on Pages:
- Path variables (`/report/<id>`) and query parameters (`?tab=charts`) are passed as keyword arguments to callable `layout`, `title`, and `description`. Unknown query params are filtered out unless the function accepts `; kwargs...`.
- `redirect_from` matches **exact static paths** (not `<var>` templates) and responds with HTTP `301` on direct navigation plus client-side redirection on SPA transitions.
- Initial HTTP responses render per-page `<title>`, `<meta name="description">`, and Open Graph / Twitter meta tags; client-side navigation updates them via a built-in clientside callback.
- Unless `suppress_callback_exceptions = true`, Pages automatically synthesizes `app.validation_layout` from all registered pages. You can also set `app.validation_layout` manually on non-Pages dynamic apps.
- Use `get_relative_path(app, "/report/42")` and `strip_relative_path(app, path)` when serving under `url_base_pathname` / `requests_pathname_prefix`.
- Extra routing dependencies can be passed via `dash(use_pages = true, routing_callback_inputs = (lang = Input("lang", "value"),))`.

---

### 5.2 Partial Property Updates with `Patch`

**Before (resending the whole figure):**

```julia
callback!(app, Output("chart", "figure"), Input("add-trace", "n_clicks"), State("chart", "figure")) do n, fig
    # Had to pull the entire figure back over the wire, mutate/copy, and resend it all.
end
```

**After (sending only the diff via `Patch()`):**

```julia
using Dash

app = dash()
app.layout = html_div([
    html_button("Add trace", id = "add-trace", n_clicks = 0),
    dcc_graph(
        id = "chart",
        figure = (
            data = [(x = [1, 2], y = [3, 4], name = "A")],
            layout = (title = (text = "Init",),),
        ),
    ),
    html_ul(Any[], id = "items"),
])

callback!(app, Output("chart", "figure"), Input("add-trace", "n_clicks"); prevent_initial_call = true) do n
    p = Patch()
    p["layout"]["title"]["text"] = "Run #$(n)"                       # Assign
    push!(p["data"], (x = [1, 2], y = [n, n + 1], name = "Trace $(n)")) # Append
    p["data"][1]["name"] = "Baseline"                                # 1-based -> JS index 0
    p["data"][-1]["mode"] = "lines+markers"                          # negative -> last item
    return p
end

callback!(app, Output("items", "children"), Input("add-trace", "n_clicks"); prevent_initial_call = true) do n
    p = Patch()
    pushfirst!(p, html_li("Latest #$(n)"))                           # Prepend
    return p
end
```

Supported `Patch` operations:
- Assignment & arithmetic: `p[k] = v`, `p["n"] += 1` (and `-=`, `*=`, `/=`)
- Lists: `push!` (Append), `pushfirst!` (Prepend), `append!` (Extend), `insert!(p, i, v)` (1-based `i`, or negative from end), `delete!(p, i)`, `remove!(p, value)`, `reverse!`, `empty!`
- Dicts: `merge!(p, dict)` / `merge!(p; k = v)`, `delete!(p, key)`
- Indexing rules: positive integers are **1-based** (converted to `i - 1` for JS); negative integers pass through unchanged (`-1` is the last element); `0` throws `ArgumentError`. `Patch` is write-only (cannot be read or iterated).

---

### 5.3 `set_props`, `allow_duplicate`, `running`, `on_error`, Pattern-Matching & Clientside JS

```julia
using Dash

app = dash(
    on_error = err -> set_props("status", (children = "App error: $(sprint(showerror, err))",)),
)

app.layout = html_div([
    dcc_input(id = "item", value = "Julia"),
    html_button("Add", id = "add-btn", n_clicks = 0),
    html_button("Reset", id = "reset-btn", n_clicks = 0),
    html_button("Audit", id = "audit-btn", n_clicks = 0),
    html_div(id = "log", children = ""),
    html_div(id = "status", children = ""),
    html_button("Row 1", id = (type = "row-btn", index = 1), n_clicks = 0),
    html_div(id = "row-summary"),
])

# running + set_props + per-callback on_error
callback!(
    app,
    Output("log", "children"),
    Input("add-btn", "n_clicks"),
    State("item", "value");
    prevent_initial_call = true,
    running = [(Output("add-btn", "disabled"), true, false)],
    on_error = err -> begin
        set_props("status", (children = "Validation failed: $(err.msg)",))
        return no_update()
    end,
) do _, item
    isempty(strip(something(item, ""))) && error("item cannot be empty")
    set_props("status", (children = "Saved $(item)",))
    return "Last item: $(item)"
end

# Duplicate output targeting "log.children"
callback!(
    app,
    Output("log", "children"; allow_duplicate = true),
    Input("reset-btn", "n_clicks");
    prevent_initial_call = true,
) do _
    set_props("status", (children = "Cleared",))
    return ""
end

# No-output callback for side effects / set_props
callback!(app, Input("audit-btn", "n_clicks"), State("log", "children"); prevent_initial_call = true) do n, log_text
    set_props("status", (children = "Audit #$(n): $(length(something(log_text, ""))) chars",))
end

# Pattern-matching improvements: MATCH in Input without MATCH in Output + allow_optional
callback!(
    app,
    Output("row-summary", "children"),
    Input((type = "row-btn", index = MATCH), "n_clicks"),
    State("optional-note", "value"; allow_optional = true);
    prevent_initial_call = true,
) do n, note
    tid = callback_context().triggered_id
    return "Row $(tid.index) clicked $(n)x (note: $(something(note, "none")))"
end
```

Key details:
- **`allow_duplicate = true`** requires `prevent_initial_call = true` (or `dash(prevent_initial_callbacks = true)`). To allow an initial call anyway, pass `prevent_initial_call = "initial_duplicate"` (or `:initial_duplicate`).
- **`on_error`** runs inside the active `callback_context()`, so it can call `set_props(...)` or return replacement output values. Returning `nothing` from an `on_error` handler on a callback with outputs behaves like `no_update()`. `PreventUpdate` is never caught by `on_error`.
- **`partial_pattern = true`** on `Output`/`Input`/`State` matches dict IDs that carry extra keys beyond the pattern (e.g., `Input((type = "btn",), "n_clicks"; partial_pattern = true)` matches `(type = "btn", index = 1, page = "home")`).
- **Clientside JS** supports `dash_clientside.Patch`, `dash_clientside.set_props`, and `dash_clientside.callback_context.triggered_id`:

  ```julia
  callback!("""function(n) {
      const id = dash_clientside.callback_context.triggered_id;
      dash_clientside.set_props("status", {children: "Clicked " + id + " #" + n});
      return new dash_clientside.Patch().append([], "Note " + n).build();
  }""", app, Output("notes", "children"), Input("note-btn", "n_clicks"); prevent_initial_call = true)
  ```

---

### 5.4 Grouped Callbacks and the Richer `callback_context`

**Before (positional only — fragile when callbacks grow):**

```julia
callback!(app, Output("summary", "children"), Output("meta", "children"),
          Input("book", "value"), Input("qty", "value"), State("note", "value")) do book, qty, note
    return ("$(qty)x $(book) ($(note))", "updated")
end
```

**After (named/nested grouping + richer `callback_context()`):**

```julia
using Dash

app = dash()
app.layout = html_div([
    dcc_input(id = "book", value = "Dune"),
    dcc_input(id = "qty", value = 2),
    dcc_input(id = "note", value = "hardcover"),
    html_div(id = "summary"),
    html_div(id = "meta"),
])

callback!(
    app;
    outputs = (summary = Output("summary", "children"), meta = Output("meta", "children")),
    inputs = (
        book = Input("book", "value"),
        qty = Input("qty", "value"),
        note = State("note", "value"), # State leaves can be mixed freely inside `inputs`
    ),
) do args
    ctx = callback_context()
    who = ctx.triggered_id                       # "book" (or NamedTuple for pattern IDs, or nothing)
    user = get(ctx.headers, "X-User", "guest")   # request headers, cookies, path, args, origin, remote
    book_changed = ctx.args_grouping.book.triggered
    return (
        meta = "triggered=$(who) book_changed=$(book_changed) user=$(user)",
        summary = "$(args.qty)x $(args.book) ($(args.note))", # order does not matter — matched by name
    )
end
```

`callback_context()` fields now include:
- `triggered_id` (`String`, `NamedTuple`, or `nothing`) and `triggered_prop_ids` (`Dict{String, IdTypes}`)
- `args_grouping`, `outputs_grouping`, `using_args_grouping`, `using_outputs_grouping` (each input/state leaf has `(id, property, value, str_id, triggered)`)
- Request metadata: `headers`, `cookies`, `path`, `args` (query params `Dict{String, String}`), `origin`, and `remote` (peer IP under `run_server`, `nothing` under a direct `make_handler` call)
- Existing fields: `response`, `inputs`, `states`, `outputs_list`, `inputs_list`, `states_list`, `triggered`

Grouped callbacks accept arbitrary nesting of `NamedTuple`, `Dict`, `Tuple`, and `Vector`, and you can also pass a separate `state = ...` keyword (the callback then receives `(grouped_inputs, grouped_state)`).

---

### 5.5 Background Callbacks (Progress, Cancel, Caching, Managers)

Background callbacks execute asynchronously on Julia tasks (`Threads.@spawn`) so long-running jobs do not block other users or fast callbacks. Start Julia with `-t 2` or `-t auto` for CPU-bound jobs (see [Section 8](#8-threads-when-you-need-julia--t-2-or--t-auto)).

```julia
using Dash

cache_epoch = Ref(1)
manager = TaskBackgroundCallbackManager(expire = 300) # optional cache TTL in seconds

app = dash(background_callback_manager = manager)
app.layout = html_div([
    html_button("Run job", id = "run-btn", n_clicks = 0),
    html_button("Cancel", id = "cancel-btn", n_clicks = 0, disabled = true),
    html_div(id = "prog-label"),
    html_div(id = "job-result"),
])

callback!(
    app,
    Output("job-result", "children"),
    Input("run-btn", "n_clicks");
    prevent_initial_call = true,
    background = true,
    interval = 250,                                          # poll interval in ms (default 1000)
    progress = [Output("prog-label", "children")],           # adds `set_progress` as 1st callback arg
    progress_default = ["Idle"],
    cancel = [Input("cancel-btn", "n_clicks")],
    running = [
        (Output("run-btn", "disabled"), true, false),
        (Output("cancel-btn", "disabled"), false, true),
    ],
    cache_by = [() -> cache_epoch[]],                        # bump cache_epoch[] to invalidate
) do set_progress, n
    for step in 1:5
        set_progress("Step $(step) / 5")
        sleep(0.5)
    end
    return "Finished run #$(n)"
end
```

Background callback options and manager API:
- **Caching:** pass `cache = true` (keyed on callback ID + arguments), `cache_by = [() -> ...]` (zero-arg invalidation functions), `cache_args_to_ignore = [2]` (1-based argument indices), and `cache_ignore_triggered = false` (default `true`). Clear cached entries manually with `clear_cache!(manager)`.
- **Memory limits:** `TaskBackgroundCallbackManager` keeps at most `cache_maxsize = 128` cached results (least recently used dropped first) and forgets a finished job that nobody has polled for `job_ttl = 3600` seconds. Pass `nothing` to remove either limit. Cancelled jobs are forgotten immediately.
- **Managers:** configure per-app with `dash(background_callback_manager = mgr)` or `set_background_manager!(app, mgr)`, inspect with `get_background_manager(app)`, or override per callback with `manager = custom_mgr`. Custom distributed/disk managers can subtype `AbstractBackgroundCallbackManager`.
- **Errors:** unhandled errors in a background task are surfaced as `BackgroundCallbackError` (with `.msg`, `.backtrace`, `.cause`) and are never cached; `on_error` handlers receive the `BackgroundCallbackError` and can recover.
- **Note:** `progress` and `cancel` dependencies cannot use pattern-matching wildcards.

---

### 5.6 Streaming and WebSocket Callbacks

#### Streaming callbacks (`stream = true`)
A streaming callback receives an `emit` function as its first argument and pushes incremental NDJSON frames to the browser as they are produced (useful for LLM token streams, live query results, or incremental charts):

```julia
using Dash

app = dash() # stream_multiplexed = true by default
app.layout = html_div([
    html_button("Stream", id = "go", n_clicks = 0),
    html_div(id = "stream-out"),
])

callback!(app, Output("stream-out", "children"), Input("go", "n_clicks");
          stream = true, prevent_initial_call = true) do emit, n
    text = ""
    for word in ("Streaming", "from", "Julia", "run #$(n)!")
        text = isempty(text) ? word : "$(text) $(word)"
        emit(text)
        sleep(0.3)
    end
end
```

- Multi-output streaming accepts tuples/vectors and `no_update()` per output; `set_props` flushes alongside emitted frames; `on_error` can emit a recovery frame; `throw(PreventUpdate())` terminates the stream cleanly.
- Configure keepalive and polling with `dash(stream_multiplexed = true, stream_keepalive_interval = 15_000, stream_poll_interval = 100)`.
- `stream = true` cannot be combined with `background = true`, `api_endpoint`, or clientside callbacks.
- Live incremental streaming requires `run_server` (direct `make_handler` calls buffer the NDJSON response).

#### WebSocket callbacks (`websocket = true`)
Enable WebSockets globally with `dash(websocket_callbacks = true)` or per callback with `websocket = true`. Inside a WebSocket callback, `websocket_context()` gives bidirectional access via `ws_set_prop` and `ws_get_prop`:

```julia
using Dash

app = dash(
    websocket_callbacks = true,
    websocket_allowed_origins = ["http://127.0.0.1:8050"], # CSWSH origin allowlist
)
app.layout = html_div([
    dcc_input(id = "ws-in", value = "ping"),
    html_div(id = "ws-out"),
    html_div(id = "ws-side"),
])

callback!(app, Output("ws-out", "children"), Input("ws-in", "value");
          websocket = true, persistent = true) do val
    ws = websocket_context()
    if !isnothing(ws) && !ws.is_shutdown
        ws_set_prop(ws, "ws-side", "children", "pushed $(val)")
        # To read a live browser prop mid-callback:
        # current = ws_get_prop(ws, "ws-in", "value"; timeout = 5.0)
    end
    return "echo: $(val)"
end
```

- Combine `websocket = true, stream = true` to stream frames over the WebSocket instead of HTTP NDJSON.
- WebSocket tuning keywords on `dash(...)`: `websocket_allowed_origins`, `websocket_inactivity_timeout` (ms, default `300_000`), `websocket_heartbeat_interval` (ms, default `30_000`), `websocket_batch_delay` (seconds, default `0.005`).
- WebSocket upgrades are handled by `run_server` at `<routes_pathname_prefix>_dash-ws-callback` and enforce same-origin checks (missing or disallowed `Origin` headers get `403`).

---

### 5.7 Request Compression and `hidden` Callbacks

```julia
using Dash

app = dash()
app.layout = html_div([
    dcc_textarea(id = "big-text", value = ""),
    html_div(id = "word-count"),
    html_div(id = "internal-telemetry"),
])

# Client compresses POST payloads larger than `compress_threshold` bytes with gzip
callback!(
    app,
    Output("word-count", "children"),
    Input("big-text", "value");
    compress_payload = true,
    compress_threshold = 1_000, # default: 5_000 bytes
) do text
    "$(length(split(something(text, "")))) words"
end

# Executes normally, omitted from the DevTools callback graph
callback!(
    app,
    Output("internal-telemetry", "children"),
    Input("big-text", "value");
    hidden = true,
) do text
    "chars=$(length(something(text, "")))"
end
```

- Server-side gzip decompression enforces a streaming maximum size guard controlled by `ENV["DASH_MAX_PAYLOAD_SIZE_MB"]` (default `64` MB); malformed or oversized gzip payloads return `400`.
- Response gzip compression remains controlled by `dash(compress = true)` (default `true`).

---

### 5.8 Hooks, `health_endpoint`, `api_endpoint`, and `remount`

```julia
using Dash

# Global plugin hooks (applied once per app when make_handler / run_server runs)
Dash.Hooks.layout() do layout
    html_div([layout, html_footer("Powered by Dash.jl")])
end

Dash.Hooks.route(name = "version") do request
    (service = "dash-demo", status = "ok") # serialized as application/json
end

app = dash(health_endpoint = "health") # GET /health -> 200 "OK" (text/plain)
app.layout = html_div([
    dcc_input(id = "n", value = 5, type = "number"),
    html_button("Reset picker", id = "reset-picker", n_clicks = 0),
    html_div(id = "doubled"),
    html_div(id = "picker-box"),
])

# Expose a callback directly as a plain JSON POST endpoint (not prefixed by routes_pathname_prefix)
callback!(app, Output("doubled", "children"), Input("n", "value"); api_endpoint = "/api/double") do n
    2 * n
end

# Force React to unmount and remount a component (resetting internal client state)
callback!(app, Output("picker-box", "children"), Input("reset-picker", "n_clicks"); prevent_initial_call = true) do n
    remount(dcc_dropdown(id = "picker", options = ["A", "B", "C"]); key = "reset-$(n)")
end
```

Full `Dash.Hooks` surface:
- `Hooks.setup(f)` (`f(app)`), `Hooks.layout(f)` (`f(layout)`), `Hooks.index(f)` (`f(html)`), `Hooks.error(f)` (`f(err)` fallback when `app.on_error === nothing`)
- `Hooks.callback(f, deps...; kwargs...)` and `Hooks.clientside_callback(js, deps...; kwargs...)`
- `Hooks.route(f; name, methods = ["GET"], prefix = true)` (supports dynamic segments like `name = "items/<id>"` passed as kwargs; return `HTTP.Response`, `String` HTML, `nothing` for 204, or any JSON value)
- `Hooks.script(resources)`, `Hooks.stylesheet(resources)`, `Hooks.devtool(namespace, component_type; props, position)`
- Ordering: descending `priority`, registration order by default, at most one `final = true` hook per kind. Use `Dash.Hooks.clear!()` in tests.
- `api_endpoint` accepts `POST` with a JSON array (`[21]` -> positional args), JSON object (`{"n": 21}` -> matched by arg name or kwargs), or empty/`{}`/`[]` body -> `func()`.

---

### 5.9 Notebooks (IJulia & Pluto)

In an IJulia (Jupyter) or Pluto cell, simply returning `app` starts a background server on the first free port from `8050` and embeds an `<iframe>` inline. For explicit sizing or display modes, call `jupyter_display`:

```julia
using Dash

app = dash(title = "Notebook Demo")
app.layout = html_div([
    dcc_input(id = "x", value = "hi"),
    html_div(id = "y"),
])
callback!(app, Output("y", "children"), Input("x", "value")) do x
    uppercase(something(x, ""))
end

# Put as the last expression in a notebook cell:
jupyter_display(app; mode = :inline, width = "100%", height = 450)
```

Notebook utilities & environment variables:
- `mode`: `:inline` (iframe), `:external` (link), `:tab` (opens browser tab), `:none` (server only). (`:jupyterlab` warns and falls back to `:inline`.)
- Lifecycle: `Dash.start_server(app; host, port, server_url, restart)`, `Dash.stop_server(app)` / `Dash.stop_server(port)`, `Dash.stop_all_servers()`, `Dash.notebook_url(app)`.
- Proxy support: honors `JUPYTERHUB_SERVICE_PREFIX`, `JUPYTERHUB_HOST`, `DASH_JUPYTER_BASE_URL`, `DASH_DOMAIN_BASE`, `DASH_PORT`, and `DASH_HOST`. Set `ENV["DASH_NOTEBOOK"] = "1"` (or `"0"`) to force or disable notebook detection.

---

### 5.10 AG Grid (`DashAgGrid.jl`)

Python Dash deprecated `DataTable` in 3.3 in favor of Dash AG Grid. `DashAgGrid.jl` wraps `dash-ag-grid` **31.3.1** and exports `dag_aggrid`:

```julia
using Dash, DashAgGrid

rows = [
    (make = "Toyota",  model = "Celica",  price = 35_000),
    (make = "Ford",    model = "Mondeo",  price = 32_000),
    (make = "Porsche", model = "Boxster", price = 72_000),
]

app = dash()
app.layout = html_div([
    dag_aggrid(
        id = "grid",
        rowData = rows,
        columnDefs = [
            (field = "make", filter = true),
            (field = "model",),
            (field = "price", sortable = true),
        ],
        dashGridOptions = (rowSelection = "multiple",),
        getRowId = "params.data.model",
        style = (height = "250px", width = "100%"), # AG Grid requires an explicit height
    ),
    html_div(id = "cell-out"),
])

callback!(app, Output("cell-out", "children"), Input("grid", "cellClicked")) do cell
    isnothing(cell) ? "Click a cell" : "Clicked $(cell.colId) = $(cell.value)"
end
```

- JavaScript expression props (`getRowId`, `valueFormatter`, `cellRenderer`, etc.) are passed as strings just like in Python (e.g. `(field = "price", valueFormatter = Dict("function" => "d3.format(',.0f')(params.value)"))`); pass `dangerously_allow_code = true` for arbitrary JS expressions.
- `DashAgGrid` depends only on `DashBase = "1"`, so it adds no version coupling or precompile cycle with `Dash`.

---

### 5.11 Social Meta Tags and the DevTools Version Check

Setting `title`, `description`, or `image` on `dash(...)` automatically generates `<meta name="description">`, Open Graph (`og:*`), and Twitter Card (`twitter:*`) tags in `<head>` (for both single-page and Pages apps, without duplication):

```julia
using Dash

app = dash(
    title = "Revenue Tracker",
    description = "Live regional sales metrics",
    image = "preview.png", # resolves to /assets/preview.png (or pass an https:// URL)
)
app.layout = html_div("Dashboard")
```

- Pass `include_pages_meta = false` to suppress automatic social meta tags.
- **DevTools version check:** `dev_tools_disable_version_check` (and `ENV["DASH_DISABLE_VERSION_CHECK"]`) is wired into `_dash-config`, **but the check remains off unless `ENV["DASH_VERSION_URL"]` is set**, so the fork never contacts Plotly's Python release endpoint by default.

---

### 5.12 Built-in MCP Server

Dash.jl includes a Streamable HTTP [Model Context Protocol (MCP)](https://modelcontextprotocol.io) server (protocol version `2025-11-25`, mirroring Python Dash 4.5.2's `dash.mcp`).
- Enable via `dash(mcp_enabled = true)` (or `ENV["DASH_MCP_ENABLED"] = "true"`) or `enable_mcp!(app; path = "_mcp")`.
- Exposes callbacks as MCP tools automatically (use named functions for clean tool names), plus the built-in `get_dash_component` tool (and `get_background_task_result` / `cancel_background_task` when background callbacks exist).
- Opt individual callbacks in or out via `callback!(...; mcp_enabled = false)` or `mcp_tool!(app, Output(...); enabled, name, description)`.
- Register plain Julia functions as tools with `mcp_tool!(app, "tool_name"; description = "...") do x::Int ... end` and prompts with `mcp_prompt!(app, "prompt_name"; ...) do ... end`.
- Exposes read-only resources: `dash://layout`, `dash://components`, and (when present) `dash://pages`, `dash://page-layout/{path}`, and `dash://clientside-callbacks`.
- Adjust exposure globally with `configure_mcp!(app; include_layout, include_callbacks, include_clientside_callbacks, include_pages, expose_callback_docstrings, cache_by, cache_maxsize)`.
- **Browser access:** requests from web pages are accepted only from `localhost` origins. Allow others with `configure_mcp!(app; allowed_origins = ["https://tools.example.com"])`; anything else gets `403`. Clients that are not browsers send no `Origin` header and need no setup.
- **Stateless execution:** calling an MCP tool executes the callback on the server and returns its result to the AI client — it does **not** mutate any open browser session.

---

## 6. Step-by-Step MCP Testing Guide

Follow these steps to verify the MCP server end-to-end against `curl`, the MCP Inspector, and Claude Code.

### Step 1: Create and run a minimal MCP app

Save the following as `mcp_demo.jl`. It enables MCP on `/_mcp`, defines two exposed callbacks (`convert_temperature` and `greet_city`), and opts one callback (`internal_audit`) out with `mcp_enabled = false`:

```julia
# mcp_demo.jl
using Dash

app = dash(title = "MCP Demo", mcp_enabled = true)

app.layout = html_div([
    html_h1("MCP Demo"),
    html_label("Temperature (°C)", htmlFor = "celsius"),
    dcc_input(id = "celsius", type = "number", value = 20),
    html_div(id = "fahrenheit"),
    html_label("City", htmlFor = "city"),
    dcc_dropdown(id = "city", options = ["Boston", "Lisbon", "Tokyo"], value = "Boston"),
    html_div(id = "greeting"),
    dcc_input(id = "internal-token", type = "password", value = ""),
    html_div(id = "internal-status"),
])

function convert_temperature(celsius)
    isnothing(celsius) && return "Enter a temperature."
    f = round(celsius * 9 / 5 + 32; digits = 1)
    return "$(celsius) °C = $(f) °F"
end
callback!(convert_temperature, app, Output("fahrenheit", "children"), Input("celsius", "value"))

function greet_city(city)
    isnothing(city) && return "Pick a city."
    return "Hello from $(city)!"
end
callback!(greet_city, app, Output("greeting", "children"), Input("city", "value"))

function internal_audit(token)
    return isempty(something(token, "")) ? "locked" : "verified"
end
# Opt out so MCP clients cannot discover or call this callback:
callback!(
    internal_audit,
    app,
    Output("internal-status", "children"),
    Input("internal-token", "value");
    mcp_enabled = false,
)

port = parse(Int, get(ENV, "PORT", "8050"))
run_server(app, "127.0.0.1", port)
```

Start the server (use another `PORT` if `8050` is busy):

```sh
julia -t 2 --project=. mcp_demo.jl
```

### Step 2: Check the endpoint with `curl` JSON-RPC calls

In a second terminal, run each JSON-RPC 2.0 call against `http://127.0.0.1:8050/_mcp` (every `POST` requires `Content-Type: application/json`):

#### 2.1 `initialize`

```sh
curl -i -X POST http://127.0.0.1:8050/_mcp \
  -H "Content-Type: application/json" \
  -d '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","capabilities":{},"clientInfo":{"name":"curl","version":"1.0"}}}'
```

Expected response headers include `HTTP/1.1 200 OK`, `Content-Type: application/json`, and `Mcp-Session-Id: <32-hex-chars>`. Expected JSON shape:

```json
{
  "jsonrpc": "2.0",
  "id": 1,
  "result": {
    "protocolVersion": "2025-11-25",
    "serverInfo": { "name": "Plotly Dash", "version": "4.5.2" },
    "capabilities": {
      "tools": { "listChanged": true },
      "resources": { "listChanged": true }
    },
    "instructions": "This is a Dash web application. Dash apps are stateless: ..."
  }
}
```

(Optional: export the returned `Mcp-Session-Id` header as `SID=...` and pass `-H "Mcp-Session-Id: $SID"` on subsequent calls.)

#### 2.2 `tools/list`

```sh
curl -sS -X POST http://127.0.0.1:8050/_mcp \
  -H "Content-Type: application/json" \
  -d '{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}'
```

Expected shape: `result.tools` is an array containing **three** tools — `convert_temperature`, `greet_city`, and `get_dash_component` — each with `name`, `description`, `inputSchema`, and `outputSchema`. **`internal_audit` must not appear.**

```json
{
  "jsonrpc": "2.0",
  "id": 2,
  "result": {
    "tools": [
      {
        "name": "convert_temperature",
        "description": "fahrenheit.children: Returns content",
        "inputSchema": {
          "type": "object",
          "required": ["celsius"],
          "properties": {
            "celsius": { "type": "integer", "description": "Labeled with: Temperature (°C)..." }
          }
        },
        "outputSchema": { "..." }
      },
      { "name": "greet_city", "..." },
      { "name": "get_dash_component", "..." }
    ]
  }
}
```

#### 2.3 `tools/call`

```sh
curl -sS -X POST http://127.0.0.1:8050/_mcp \
  -H "Content-Type: application/json" \
  -d '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"convert_temperature","arguments":{"celsius":100}}}'
```

Expected shape:

```json
{
  "jsonrpc": "2.0",
  "id": 3,
  "result": {
    "content": [
      {
        "type": "text",
        "text": "{\"multi\":true,\"response\":{\"fahrenheit\":{\"children\":\"100 °C = 212.0 °F\"}}}"
      }
    ],
    "structuredContent": {
      "multi": true,
      "response": { "fahrenheit": { "children": "100 °C = 212.0 °F" } }
    },
    "isError": false
  }
}
```

You can also test the built-in component inspector tool:

```sh
curl -sS -X POST http://127.0.0.1:8050/_mcp \
  -H "Content-Type: application/json" \
  -d '{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"get_dash_component","arguments":{"component_id":"city"}}}'
```

Expected `structuredContent`: `component_id: "city"`, `component_type: "Dropdown"`, `label: ["City"]`, and `properties.value.input_to_tool: ["greet_city"]`.

#### 2.4 `resources/list`

```sh
curl -sS -X POST http://127.0.0.1:8050/_mcp \
  -H "Content-Type: application/json" \
  -d '{"jsonrpc":"2.0","id":5,"method":"resources/list","params":{}}'
```

Expected shape:

```json
{
  "jsonrpc": "2.0",
  "id": 5,
  "result": {
    "resources": [
      { "uri": "dash://layout", "name": "dash_app_layout", "mimeType": "application/json", "description": "..." },
      { "uri": "dash://components", "name": "dash_components", "mimeType": "application/json", "description": "..." }
    ]
  }
}
```

#### 2.5 `resources/read`

```sh
curl -sS -X POST http://127.0.0.1:8050/_mcp \
  -H "Content-Type: application/json" \
  -d '{"jsonrpc":"2.0","id":6,"method":"resources/read","params":{"uri":"dash://layout"}}'
```

Expected shape: `result.contents` is a 1-element array whose `uri` is `"dash://layout"`, `mimeType` is `"application/json"`, and `text` is the serialized JSON component tree (`{"type":"Div","namespace":"dash_html_components","props":{"children":[...]}}`). Reading `dash://components` returns the sorted compact list of `{"id": ..., "type": ...}` entries.

### Step 3: Connect from MCP Inspector and Claude Code

**MCP Inspector:**

```sh
npx @modelcontextprotocol/inspector
```

In the Inspector UI:
1. Choose **Streamable HTTP** as the Transport Type.
2. Enter URL `http://127.0.0.1:8050/_mcp`.
3. Click **Connect**.

**Claude Code:**

```sh
claude mcp add --transport http dash-app http://127.0.0.1:8050/_mcp
```

Verify the connection with `claude mcp list` or `/mcp` inside a Claude Code session.

### Step 4: What to try and what success looks like

1. **List tools:** you see `convert_temperature`, `greet_city`, and `get_dash_component`, and you do **not** see `internal_audit`.
2. **Call a callback tool:** invoke `convert_temperature` with `{"celsius": 100}` (or ask Claude Code *"Use the dash-app MCP server to convert 100 C"*). Success returns `"100 °C = 212.0 °F"` with `isError: false`.
3. **Inspect a component:** invoke `get_dash_component` with `{"component_id": "city"}`. Success shows the dropdown options (`["Boston", "Lisbon", "Tokyo"]`), initial value (`"Boston"`), label (`"City"`), and `input_to_tool: ["greet_city"]`.
4. **Read the layout resource:** read `dash://layout` (and `dash://components`). Success returns valid JSON describing the `Div` tree and all component IDs.

### Step 5: What to report if something fails

If a check fails or an MCP client refuses to connect, capture and share these three items:
1. **Server log:** full stdout/stderr from the Julia process running `mcp_demo.jl` (including Julia version and `julia -t ...` flags).
2. **Exact request:** URL, HTTP method, headers (especially `Content-Type`, `Accept`, `Mcp-Session-Id`), and JSON-RPC body (or client name/version, e.g. MCP Inspector or Claude Code version).
3. **Exact response:** HTTP status code, response headers (including `Content-Type` and `Mcp-Session-Id`), and raw response body.

---

## 7. Custom Components

You have two paths for building custom UI elements:

### Path A: Pure-Julia Composite Components (Recommended for most UI)
Compose existing `html_*`, `dcc_*`, and `dbc_*` components into a Julia function and wire behavior with pattern-matching callbacks (`MATCH`).
- **Best for:** tiered/cascading dropdowns, custom filter bars, reusable KPI cards, form widgets.
- **Why it's better now:** `MATCH` (including `MATCH` in inputs with fixed outputs), `set_props`, `Patch`, `allow_duplicate`, and clientside callbacks let you encapsulate widget logic cleanly without Node/webpack. Use `Dash.Hooks` if you want a package to auto-inject CSS or register callbacks across apps.

### Path B: Custom React 18 Components (For JS libraries / complex browser state)
Because the fork runs **React 18.3.1** and **Dash 4.5.2**, modern React libraries work out of the box:
1. Build your React component with Dash's standard `dash-component-boilerplate` / `dash-generate-components --jl-prefix mypkg`.
2. Do not read `props.loading_state` unconditionally (removed in Dash 3/4).
3. Ship the generated Julia package registering its JS/CSS bundle with `DashBase.ResourcePkg`.
4. If a prop other than `children` can hold components, list it in a `dash-metadata.json` in the folder you pass to `ResourcePkg`. Without it the renderer receives raw component data and React fails:

   ```json
   {
     "schema_version": 1,
     "namespace": "my_components",
     "children_props": {
       "Button": ["icon", "loader.label"],
       "Slider": ["marks[]{}"]
     }
   }
   ```

   | Path | Components can be in |
   |---|---|
   | `icon` | the prop itself, or an array in it |
   | `loader.label` | a field of an object |
   | `slots{}` | any value of an object |
   | `marks[]{}` | any field of each object in an array |
   | `options[].label` | one field of each item in an array |

   Prefer `marks[]{}` when every item is an object. With `options[].label` the renderer looks only at the first item, so if that one has no label, components in later items fail. Use it when items can also be plain strings or numbers, which `[]{}` would blank out.
5. See `DashAgGrid.jl` (`https://github.com/matheusdelimasilva/DashAgGrid.jl`) for a working reference of a standalone React 18 component package plugged into `Dash.jl` via `DashBase = "1"`.

### Example: Custom Tiered Dropdown (Pure Julia)

A reusable 2-tier dropdown (Category -> Item) that can be instantiated multiple times on the same page with different IDs:

```julia
using Dash

const TIER_DATA = Dict(
    "Fruits"     => ["Apple", "Banana", "Mango"],
    "Vegetables" => ["Carrot", "Spinach", "Broccoli"],
    "Grains"     => ["Oats", "Quinoa", "Rice"],
)

"""
    tiered_dropdown(id::String; data = TIER_DATA)

Reusable 2-tier dropdown component. Read the selected value from
`Input((type = "tier-item", index = id), "value")`.
"""
function tiered_dropdown(id::String; data = TIER_DATA)
    categories = sort(collect(keys(data)))
    html_div(className = "tiered-dropdown", style = (display = "flex", gap = "0.5rem")) do
        dcc_dropdown(
            id = (type = "tier-cat", index = id),
            options = categories,
            placeholder = "Select tier 1...",
            style = (flex = "1",),
        ),
        dcc_dropdown(
            id = (type = "tier-item", index = id),
            options = String[],
            placeholder = "Select tier 2...",
            disabled = true,
            style = (flex = "1",),
        )
    end
end

"""
    register_tiered_dropdown!(app; data = TIER_DATA)

Register the pattern-matching callback once per app to power all `tiered_dropdown` instances.
"""
function register_tiered_dropdown!(app; data = TIER_DATA)
    callback!(
        app,
        Output((type = "tier-item", index = MATCH), "options"),
        Output((type = "tier-item", index = MATCH), "value"),
        Output((type = "tier-item", index = MATCH), "disabled"),
        Input((type = "tier-cat", index = MATCH), "value");
        prevent_initial_call = true,
    ) do category
        if isnothing(category) || !haskey(data, category)
            return (String[], nothing, true)
        end
        items = data[category]
        return (items, first(items), false)
    end
end

# --- Usage in an app ---
app = dash()
app.layout = html_div([
    html_h3("Primary Selection"),
    tiered_dropdown("primary"),
    html_h3("Secondary Selection"),
    tiered_dropdown("secondary"),
    html_p(id = "summary"),
])

register_tiered_dropdown!(app)

callback!(
    app,
    Output("summary", "children"),
    Input((type = "tier-item", index = "primary"), "value"),
    Input((type = "tier-item", index = "secondary"), "value"),
) do primary, secondary
    "Primary: $(something(primary, "—")) | Secondary: $(something(secondary, "—"))"
end
```

**Tip:** To make a widget zero-setup across apps, wrap `register_tiered_dropdown!` in `Dash.Hooks.callback` or `Dash.Hooks.setup` inside your internal UI library package.

---

## 8. Threads: When You Need `julia -t 2` or `-t auto`

`run_server` executes every HTTP callback inside `Threads.@spawn`, and `TaskBackgroundCallbackManager` runs background jobs with `Threads.@spawn`.

- **1 thread (`julia` default):** I/O-bound callbacks (`sleep`, database queries, HTTP calls) yield cooperatively and run concurrently without blocking each other. However, **CPU-bound callbacks** (tight Julia loops, heavy matrix/DataFrame work) will occupy the single OS thread and delay all other requests, background poll responses, and streaming frames until the computation finishes.
- **2+ threads (`julia -t 2` or `julia -t auto`):** Recommended whenever your app uses `background = true`, `stream = true`, WebSocket callbacks, or CPU-intensive callbacks. Fast callbacks and poll/heartbeat traffic continue answering promptly while heavy work runs on another thread.
- **Thread safety:** `callback_context()` is scoped to the callback and `set_props` is lock-protected, so Dash internals are thread-safe. Both also work in tasks the callback starts with `Threads.@spawn` or `@async`; wait for those tasks before returning, because updates recorded after the response is built are lost. If your own callbacks mutate shared globals (e.g. a shared `Dict`, cache, or `Ref`), protect them with a `ReentrantLock` or `Threads.Atomic`.

---

## 9. Known Differences from Python Dash 4.5.2 and Current Limitations

- **No zero-input callbacks:** every callback must declare at least one `Input` (`callback!` rejects empty inputs).
- **No automatic `pages/` folder scanning:** register pages explicitly with `register_page!(app, ...)` rather than relying on directory discovery. Also, `redirect_from` matches exact static paths, not `<var>` path templates.
- **In-process background manager only:** only `TaskBackgroundCallbackManager` (in-process `Threads.@spawn` + in-memory cache) ships out of the box; there is no built-in Diskcache or Celery manager, though you can implement `AbstractBackgroundCallbackManager`.
- **Cancelled background jobs are not killed mid-run:** Julia tasks cannot be safely killed asynchronously. Cancelling a background job immediately stops polling (returns `204`) and discards any subsequent progress, `set_props`, or return values, but the Julia task itself runs to completion in the background unless your code checks a cancellation flag.
- **Multiplexed streaming defaults on:** `dash(stream_multiplexed = true)` is the default in Dash.jl (Python defaults it to `false`). Behind a multi-worker load balancer without sticky sessions, set `stream_multiplexed = false`.
- **Notebook limitations:** `mode = :jupyterlab` falls back to `:inline` with a warning (the Python JupyterLab extension is not ported). The lightweight notebook background server does not perform WebSocket upgrades or live streaming chunk flushes — use `run_server` when testing WebSocket or streaming callbacks. Remote JupyterHub setups require `jupyter-server-proxy` (`JUPYTERHUB_SERVICE_PREFIX` or `DASH_JUPYTER_BASE_URL`).
- **`DashBootstrapComponents` stays at 1.4.1:** the registered 1.4.1 package works on React 18 / Dash 4.5.2, but newer upstream Python DBC 2.x additions are not wrapped yet.
- **Version check off by default:** `disable_version_check` stays `true` unless `ENV["DASH_VERSION_URL"]` is configured, because Plotly's upstream endpoint reports Python Dash versions.
- **`Patch` indexing & naming:** positive indices are 1-based (Julia convention) and prepending uses `pushfirst!` rather than `prepend!`. Negative indices follow Python/JS convention (`-1` = last).

---

## 10. Troubleshooting

| Symptom | Likely cause & fix |
|---|---|
| `allow_duplicate requires prevent_initial_call to be true` | Pass `prevent_initial_call = true` (or `prevent_initial_call = "initial_duplicate"` / `:initial_duplicate`) on callbacks with `allow_duplicate = true`. |
| Background or concurrent callbacks still block fast requests | Julia was started with 1 thread. Restart with `julia -t 2` or `julia -t auto`. |
| `dag_aggrid` renders blank or crashes immediately | Ensure `style = (height = "300px", width = "100%")` is set on `dag_aggrid`. Always use `DashAgGrid.jl` (31.3.1+); `dash-ag-grid` 31.2.0 crashes on Dash 3/4 due to removed `loading_state`. |
| WebSocket handshake fails with `403` | Same-origin CSWSH protection rejected the request. Ensure the client sends a matching `Origin` header or add allowed origins via `dash(websocket_allowed_origins = ["http://localhost:*"])`. Also make sure you serve via `run_server`, not `make_handler` alone. |
| Streaming callback arrives all at once instead of incrementally | Serve with `run_server` (not direct `make_handler`). If behind Nginx or another proxy, disable proxy buffering (`X-Accel-Buffering: no` is already sent by Dash.jl). |
| Multiplexed stream returns `403` | Missing/forged `?endId=` query parameter, or multiple workers with different auto-generated signing secrets. Set a consistent `ENV["DASH_SECRET_KEY"]` across workers (or disable multiplexing with `stream_multiplexed = false`). |
| `` `register_page!` requires `dash(use_pages = true)` `` or `` `page_container()` not found `` | Create the app with `dash(use_pages = true)` and include `page_container()` in any custom `app.layout`. |
| Callback validation errors on multi-page apps | Set `app.validation_layout` to a component containing all page layouts (automatic under `use_pages = true`), or pass `dash(suppress_callback_exceptions = true)`. |
| `Patch` throws `ArgumentError` on `p[0]` or `for x in p` | `Patch` indices are 1-based (negative from end; `0` is invalid) and `Patch` objects are write-only. |
| `callback_context() is only available from a callback processing function` | Only call `callback_context()` or `set_props(...)` inside a running callback, a task it started, or its `on_error` handler. |
| Notebook server says port already in use | Run `Dash.stop_server(port)` or `Dash.stop_all_servers()`, or omit `port` to pick the next free port automatically. |
| MCP endpoint returns `404` or `415` | `404`: ensure `dash(mcp_enabled = true)` or `enable_mcp!(app)` is called *before* `make_handler`/`run_server`, and include `routes_pathname_prefix` in the URL. `415`: send `-H "Content-Type: application/json"`. |
