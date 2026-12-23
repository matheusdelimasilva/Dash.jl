# Change Log for Dash for Julia
All notable changes to this project will be documented in this file. This project adheres to Semantic Versioning.

## [1.6.0-DEV] - Unreleased

Modernization release bringing the bundled front end and server features up to parity with Python Dash 4.5.2 while maintaining drop-in compatibility with Dash.jl 1.5.

### Added
- **Dash 4.5.2 front end:** updated bundled `dash-renderer` (`3.5.5`), React `18.3.1`, Plotly.js `4.3.1`, and core/HTML/table components with new component props (`dcc_dropdown` component labels/`debounce`/`search_order`/`closeOnSelect`, `dcc_loading` `delay_show`/`delay_hide`/`target_components`/`custom_spinner`/`overlay_style`, `dcc_upload` `enable_folder_selection`, `dcc_button`, slider tooltip templates, and `dcc_graph` `displayNotifier`).
- **Partial property updates (`Patch`):** added `Patch()` and `remove!` supporting `Assign`, `Append` (`push!`), `Prepend` (`pushfirst!`), `Extend` (`append!`), `Insert` (`insert!`), `Remove` (`remove!`), `Delete` (`delete!`), `Merge` (`merge!`), `Reverse` (`reverse!`), `Clear` (`empty!`), and arithmetic (`+`, `-`, `*`, `/`) with 1-based positive indices and Python/JS negative indices.
- **Modern callback capabilities:**
  - `Output(...; allow_duplicate = true)` with SHA-256 input disambiguation and `prevent_initial_call = true` / `"initial_duplicate"` / `:initial_duplicate` validation.
  - `set_props(id, props)` side-channel property updates (`sideUpdate` wire payload) and no-output callbacks (`callback!(app, Input(...), ...)`).
  - `running = [(Output(...), during, after)]` on both normal and background callbacks.
  - Per-callback and app-level `on_error` handlers with full `callback_context()` access.
  - Flexible grouped/named callbacks (`callback!(app; outputs = ..., inputs = ..., state = ...)`) supporting nested `NamedTuple`, `Dict`, `Tuple`, and `Vector` structures.
  - Pattern-matching improvements: `MATCH` in `Input`/`State` without `MATCH` in `Output`, `partial_pattern = true`, and `allow_optional = true`.
  - Richer `callback_context()`: `triggered_id`, `triggered_prop_ids`, `args_grouping`, `outputs_grouping`, `using_args_grouping`, `using_outputs_grouping`, `headers`, `cookies`, `path`, `args`, `origin`, and `remote`.
  - Clientside `dash_clientside.Patch`, `dash_clientside.set_props`, and `callback_context.triggered_id`.
- **Background callbacks:** added `background = true`, `interval`, `progress`, `progress_default`, `cancel`, `cache`, `cache_by`, `cache_args_to_ignore`, `cache_ignore_triggered`, `manager`, `AbstractBackgroundCallbackManager`, `TaskBackgroundCallbackManager`, `BackgroundCallbackError`, `set_background_manager!`, `get_background_manager`, and `clear_cache!`.
- **Streaming and WebSocket callbacks:**
  - Incremental NDJSON streaming (`stream = true`, `do emit, args...`) with multiplexed `StreamHub` enabled by default (`stream_multiplexed`, `stream_keepalive_interval`, `stream_poll_interval`, `StreamCallbackError`).
  - Bidirectional WebSocket callbacks (`dash(websocket_callbacks = true)`, per-callback `websocket = true`, `persistent = true`, `websocket_allowed_origins`, `websocket_context()`, `ws_set_prop`, `ws_get_prop`, `WebSocketCallbackError`, `WebsocketDisconnected`).
- **Multi-page apps (`Pages`):** opt-in `dash(use_pages = true)` with `register_page!`, path templates (`/report/<id>`), query kwargs, `redirect_from` (HTTP 301 & client redirect), per-page `<title>` and social meta tags, automatic and custom 404 pages, `page_container()`, `page_registry(app)`, `get_relative_path`, `strip_relative_path`, `routing_callback_inputs`, `app.validation_layout`, and vector `app.layout`.
- **Hooks, routes, and layout helpers:**
  - Global plugin hook system (`Dash.Hooks`: `setup`, `layout`, `index`, `route`, `error`, `callback`, `clientside_callback`, `script`, `stylesheet`, `devtool`, `get_hooks`, `clear!`).
  - `dash(health_endpoint = "health")` returning `200 OK` (`text/plain`).
  - `callback!(...; api_endpoint = "/api/...")` exposing callbacks as plain JSON `POST` routes.
  - `remount(component; key = nothing)` wrapper (`_dashprivate_remount`) to reset browser component state.
- **Components in third-party props:** component packages can ship a `dash-metadata.json` that lists the props that take components, such as a button's icon. Those components now render and work in callbacks. An invalid file stops the app at startup with an error naming the package.
- `find_component(layout, id)` finds a component anywhere in a layout, including inside component-valued props.
- **Developer tooling & payload compression:**
  - Request payload gzip decompression (`compress_payload = true`, `compress_threshold`, `DASH_MAX_PAYLOAD_SIZE_MB` streaming size guard, `PayloadDecompressionError`).
  - `hidden = true` callbacks omitted from the DevTools callback graph.
  - Automatic Open Graph and Twitter Card social meta tags from `app.title`, `app.description`, and `app.image` (`include_pages_meta`).
  - DevTools version check plumbing (`dev_tools_disable_version_check`, `DASH_DISABLE_VERSION_CHECK`, `DASH_VERSION_URL`; stays off unless `DASH_VERSION_URL` is configured).
- **Model Context Protocol (MCP) server:** Streamable HTTP MCP server (`2025-11-25`) enabled via `dash(mcp_enabled = true, mcp_path = "_mcp")` or `enable_mcp!`, plus `configure_mcp!`, `mcp_tool!`, `mcp_prompt!`, per-callback `mcp_enabled`, built-in `get_dash_component` and background task tools, and `dash://layout`, `dash://components`, `dash://pages`, `dash://page-layout/{path}`, and `dash://clientside-callbacks` resources.
- **Notebook integration:** inline display in IJulia and Pluto via `Base.show(::IO, ::MIME"text/html", ::DashApp)` and `jupyter_display(app; mode, width, height, host, port, server_url, restart)` with `Dash.start_server`, `Dash.stop_server`, `Dash.stop_all_servers`, `Dash.notebook_url`, and JupyterHub/proxy environment variable support.
- **Legacy compatibility helpers:** `Dash.modernize_figure` automatic copy-on-write translation of `*mapbox` traces, `layout.mapbox`, and legacy string `title`/`titlefont`/`titleside` for Plotly.js 4, plus a compatibility wrapper for `dcc_logoutbutton`.

### Changed
- `run_server` executes callback handlers concurrently via `Threads.@spawn` and handles WebSocket upgrades and streaming HTTP responses directly on the HTTP stream.
- `GET /_dash-dependencies` includes extended Dash 4.5.2 callback metadata (`no_output`, `hidden`, `websocket`, `persistent`, `compress_payload`, `compress_threshold`, and optional `stream`, `running`, `background`, `outputs_meta`), while direct `JSON3.write` of `Output`/`Input`/`State` keeps the legacy `{id, property}` shape.
- `_dash-config` mints a signed `end_id` token (using `ENV["DASH_SECRET_KEY"]` or a random per-process secret), causing the renderer to append `?endId=...` to `/_dash-update-component` URLs.
- `dash(stream_multiplexed = true)` defaults to `true` (in-process `StreamHub`).

### Fixed
- `callback_context()`, `set_props` and `websocket_context()` work in tasks a callback starts with `Threads.@spawn` or `@async`. They used to fail there, because the context was looked up by task ID.
- Fixed `TaskContextStorage` memory leaks and stale context on exceptions.
- Background jobs no longer stay in memory after being cancelled or abandoned, and the result cache is bounded (`TaskBackgroundCallbackManager(cache_maxsize = 128, job_ttl = 3600)`).
- Fixed mixed-type callback argument promotion in `make_args` by collecting inputs and states into `Vector{Any}`.
- `NaN` and `Inf` in layouts and callback results are sent as `null` instead of failing the request, and a WebSocket callback whose result cannot be serialized now reports an error instead of never answering.
- The duplicate-ID check and the `page_container()` check now see components inside component-valued props, such as tab labels.
- Fixed `TableFormat.money` (`Symbol.yes` -> `DSymbol.yes`).
- A browser that stops reading its stream no longer blocks streaming callbacks for every other user.
- Added missing static asset/resource MIME types including `.svg` (`image/svg+xml`), raster images, fonts, and `.wasm`.
- The assets route only serves files below the assets folder.
- Streaming and WebSocket callbacks no longer leave a small record behind for every page visit, cancelled stream and finished callback.
- A callback request that is not valid (malformed JSON, not an object, no output) gets a `400` response instead of a `500` and an app error in the log.
- Dash.jl stops with a clear error when its bundled front-end files are missing. It used to load the Dash 2.10.2 front end instead, which every install downloaded; `Artifacts.toml` is gone.
- Fixed dot escaping in NamedTuple component IDs to use valid JSON `\u002e`.
- The MCP endpoint checks the `Origin` header and accepts web pages only from `localhost` or `allowed_origins`.
- MCP lists callbacks whose inputs are on a page of a Pages app, or only in `validation_layout`. They used to be hidden, because only the app's outer layout was searched.
- Inline JavaScript callbacks run when their first output has a pattern-matching ID, or an ID with quotes or backslashes. The browser used to fail with `Cannot read properties of undefined`.

## [0.1.0] - 2020-09-10
### Added
- Support for clientside callbacks [#30](https://github.com/plotly/Dash.jl/pull/30)
- Support for hot reloading on application or asset changes [#25](https://github.com/plotly/Dash.jl/pull/25)
- Asset serving of CSS, JavaScript, and other resources [#18](https://github.com/plotly/Dash.jl/pull/18)
- Support for passing functions as layouts [#18](https://github.com/plotly/Dash.jl/pull/18)
- Resource registry for component assets [#18](https://github.com/plotly/Dash.jl/pull/18)
- Asynchronous component loading & fingerprinting component assets [#18](https://github.com/plotly/Dash.jl/pull/18)
- Developer tools UI support [#18](https://github.com/plotly/Dash.jl/pull/18)
- Dash environment variables are now supported [#18](https://github.com/plotly/Dash.jl/pull/18)
- Index page/layout validation now performed [#18](https://github.com/plotly/Dash.jl/pull/18)
- Support for `gzip` compression [#14](https://github.com/plotly/Dash.jl/pull/14)
- Parity with core Dash API parameters [#12](https://github.com/plotly/Dash.jl/pull/12)
- Integration tests are now supported, server startup message appears on app initialization [#21](https://github.com/plotly/Dash.jl/pull/21)

### Changed
- Dash.jl now starts via `run_server` with `host` and `port` arguments [#2](https://github.com/plotly/Dash.jl/issues/2)
- Defining layouts in Dash.jl now occurs similarly to Dash for Python/R [#1](https://github.com/plotly/Dash.jl/issues/1)

### Removed
- `make_handler` no longer used to start Dash server [#2](https://github.com/plotly/Dash.jl/issues/2)
- `layout_maker` has been removed [#18](https://github.com/plotly/Dash.jl/pull/18)
- `layout_maker` is no longer called by the app developer to define the layout [#1](https://github.com/plotly/Dash.jl/issues/1)

### Fixed
- Request headers are now properly specified [#28](https://github.com/plotly/Dash.jl/issues/28)
- Unspecified `children` now passed as `nothing` rather than undefined [#27](https://github.com/plotly/Dash.jl/issues/27)
