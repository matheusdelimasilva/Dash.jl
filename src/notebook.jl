# Notebook integration: show Dash apps inline in IJulia (Jupyter) and Pluto.
#
# Counterpart of Python Dash's `dash/_jupyter.py`. The app is served by a background
# HTTP.jl server (`start_server`) and a notebook cell whose value is a `DashApp` renders an
# <iframe> pointing at it (`Base.show(::IO, ::MIME"text/html", ::DashApp)`).
# `jupyter_display` is the explicit form with display modes and sizing.
#
# This file is meant to be `include`d into the `Dash` module (after `server.jl`); it relies on
# `make_handler`, `DashApp`, `DashConfig` and `get_setting` and uses no other Dash internals.

import UUIDs

# ---------------------------------------------------------------------------------------------
# Servers registry
# ---------------------------------------------------------------------------------------------

"""
A Dash app served in the background by `start_server`. Internal; use `start_server`,
`stop_server`, and `notebook_url`.
"""
mutable struct NotebookServer
    app::DashApp
    host::String
    port::Int
    server::HTTP.Server
    "Config of the app before the notebook rewrote `requests_pathname_prefix`; restored on stop."
    original_config::DashConfig
    "Config installed by this server; restore only if the app still carries it."
    served_config::DashConfig
    "Absolute URL a browser should use (iframe `src`)."
    url::String
    "`(callbacks, layout)` snapshot: a changed app is restarted instead of reused."
    fingerprint::Tuple{Int, UInt}
    "Stable id of the producing notebook cell (Pluto), so a re-run replaces this server."
    slot::Any
end

const NOTEBOOK_SERVERS = Dict{Int, NotebookServer}()   # port => server
const NOTEBOOK_LOCK = ReentrantLock()

# Token of the `_alive_` route, as `JupyterDash.alive_token` in Python: it lets us tell our own
# server from a foreign process on the same port.
const NOTEBOOK_ALIVE_TOKEN = string(UUIDs.uuid4())

const NOTEBOOK_DEFAULT_PORT = 8050

# ---------------------------------------------------------------------------------------------
# Environment detection
# ---------------------------------------------------------------------------------------------

_env_flag(name) = lowercase(strip(get(ENV, name, "")))
const _TRUE_FLAGS = ("1", "true", "yes", "on")
const _FALSE_FLAGS = ("0", "false", "no", "off")

function _ijulia_inited()
    isdefined(Main, :IJulia) || return false
    mod = getfield(Main, :IJulia)
    mod isa Module && isdefined(mod, :inited) || return false
    v = getfield(mod, :inited)
    return (v isa Base.RefValue ? v[] : v) === true
end

"""
    notebook_environment() -> Union{Symbol, Nothing}

`:pluto`, `:ijulia`, `:notebook` (forced), or `nothing` outside a notebook.

Detection looks for a *running* kernel (`Main.IJulia.inited`, `Main.PlutoRunner`), so a plain
`using IJulia` in the REPL does not count. `ENV["DASH_NOTEBOOK"]` overrides it: `1`/`true`
forces notebook behaviour (for example in Quarto or another Jupyter front end whose kernel is
not detected), `0`/`false` disables it.
"""
function notebook_environment()
    flag = _env_flag("DASH_NOTEBOOK")
    flag in _FALSE_FLAGS && return nothing
    isdefined(Main, :PlutoRunner) && return :pluto
    _ijulia_inited() && return :ijulia
    flag in _TRUE_FLAGS && return :notebook
    return nothing
end

"""
Stable id of the cell that is currently running, or `nothing`. Only Pluto exposes one
(`PlutoRunner.currently_running_cell_id`); it is what lets a reactive re-run of a cell replace
the server of its previous run.
"""
function notebook_slot()
    isdefined(Main, :PlutoRunner) || return nothing
    try
        ref = getfield(getfield(Main, :PlutoRunner), :currently_running_cell_id)
        return ref isa Base.RefValue ? ref[] : ref
    catch
        return nothing
    end
end

# ---------------------------------------------------------------------------------------------
# Proxy / URL logic
# ---------------------------------------------------------------------------------------------

"""
    notebook_proxy_base() -> Union{String, Nothing}

Base path under which `jupyter-server-proxy` exposes this kernel's ports, without a trailing
slash, or `nothing` when no proxy is detected. Sources, in order:

- `ENV["DASH_JUPYTER_BASE_URL"]`: explicit base, e.g. `/jupyter` for a plain Jupyter server
  started with `--ServerApp.base_url=/jupyter`. An empty value (`""`) means the server root.
- `ENV["JUPYTERHUB_SERVICE_PREFIX"]`: set by JupyterHub and Binder, e.g. `/user/alice/`.

The app is then reached at `<base>/proxy/<port>/`, the layout `jupyter-server-proxy` provides.
"""
function notebook_proxy_base()
    haskey(ENV, "DASH_JUPYTER_BASE_URL") && return _normalize_base(ENV["DASH_JUPYTER_BASE_URL"])
    prefix = strip(get(ENV, "JUPYTERHUB_SERVICE_PREFIX", ""))
    isempty(prefix) && return nothing
    return _normalize_base(prefix)
end

# "/user/alice/" -> "/user/alice"; "/" or "" -> "" (server root)
function _normalize_base(base)
    trimmed = strip(strip(base), '/')
    return isempty(trimmed) ? "" : "/" * trimmed
end

_display_host(host::AbstractString) =
    host in ("0.0.0.0", "") ? "127.0.0.1" : host in ("::", "[::]") ? "localhost" : String(host)

"""
    notebook_urls(app, host, port; server_url = nothing, proxy_base = notebook_proxy_base())
        -> (requests_pathname_prefix, url)

Where the browser reaches `app` served on `host:port`, and the `requests_pathname_prefix` the
app must use for that to work (Python's `run_app` computes the same pair).

- Behind a proxy (`proxy_base` given): prefix `<base>/proxy/<port><routes_pathname_prefix>`
  and a root-relative URL, which resolves against whatever origin the notebook page has (add
  `JUPYTERHUB_HOST` or pass `server_url` for an absolute one). The proxy strips
  `<base>/proxy/<port>` before forwarding, so `routes_pathname_prefix` stays as configured.
- Otherwise the app's own `requests_pathname_prefix` (with `{port}` substituted) and
  `http://host:port`, or `https://\$DASH_DOMAIN_BASE` (set by Dash Enterprise).
- `server_url` always wins for the origin part.
"""
function notebook_urls(app::DashApp, host::AbstractString, port::Integer;
                       server_url = nothing, proxy_base = notebook_proxy_base())
    routes = get_setting(app, :routes_pathname_prefix)
    if proxy_base === nothing
        requests = replace(get_setting(app, :requests_pathname_prefix), "{port}" => string(port))
    else
        requests = string(proxy_base, "/proxy/", port, routes)
    end

    if server_url !== nothing
        origin = rstrip(String(server_url), '/')
    elseif proxy_base !== nothing
        origin = rstrip(get(ENV, "JUPYTERHUB_HOST", ""), '/')
    elseif !isempty(get(ENV, "DASH_DOMAIN_BASE", ""))
        origin = "https://" * ENV["DASH_DOMAIN_BASE"]
    else
        origin = string("http://", _display_host(host), ":", port)
    end
    return requests, origin * requests
end

# ---------------------------------------------------------------------------------------------
# Background server
# ---------------------------------------------------------------------------------------------

_with_requests_prefix(cfg::DashConfig, prefix::AbstractString) = DashConfig(
    (f === :requests_pathname_prefix ? String(prefix) : getfield(cfg, f) for f in fieldnames(DashConfig))...)

_fingerprint(app::DashApp) = (length(app.callbacks), objectid(app.layout))

function _ip(host::AbstractString)
    host == "localhost" && return Sockets.localhost
    try
        return parse(IPAddr, host)
    catch
        return Sockets.getaddrinfo(host)
    end
end

function _env_port()
    raw = strip(get(ENV, "DASH_PORT", ""))
    isempty(raw) && return nothing
    p = tryparse(Int, raw)
    (p === nothing || !(0 < p < 65536)) && throw(ArgumentError("ENV[\"DASH_PORT\"] = $(repr(raw)) is not a valid port"))
    return p
end

# Stops the HTTP server, closes its sockets and restores the app's config. Idempotent.
function _shutdown!(ns::NotebookServer)
    try
        # `close` waits for idle keep-alive connections of the browser; we want the port now.
        isdefined(HTTP, :forceclose) ? HTTP.forceclose(ns.server) : close(ns.server)
    catch err
        err isa Union{Base.IOError, EOFError, InvalidStateException} || @debug "Dash notebook server shutdown" exception = err
    end
    delete!(NOTEBOOK_SERVERS, ns.port)
    ns.app.config === ns.served_config && setfield!(ns.app, :config, ns.original_config)  # `app.config = ` is read-only
    return nothing
end

_wrap_alive(handler, alive_path::String) = function (request::HTTP.Request)
    if request.method == "GET" && first(split(request.target, '?'; limit = 2)) == alive_path
        return HTTP.Response(200, ["Content-Type" => "text/plain"], body = "Alive")
    end
    return handler(request)
end

function _wait_alive(host::AbstractString, port::Integer, alive_path::AbstractString; timeout = 10.0)
    url = string("http://", _display_host(host), ":", port, alive_path)
    deadline = time() + timeout
    last_error = nothing
    while time() < deadline
        try
            resp = HTTP.get(url; retry = false, status_exception = false, readtimeout = 5, connect_timeout = 5)
            String(resp.body) == "Alive" && return nothing
            last_error = "unexpected response $(resp.status) from $url"
        catch err
            last_error = err
        end
        sleep(0.05)
    end
    error("The Dash notebook server on $host:$port did not become ready: $last_error")
end

# Binds `host:port`; `port === nothing` picks the first free one from `NOTEBOOK_DEFAULT_PORT`.
# `fallback` makes a taken `port` fall back to that search instead of failing.
function _listen(ip::IPAddr, port::Union{Int, Nothing}; fallback::Bool)
    if port !== nothing
        try
            return Int(port), Sockets.listen(Sockets.InetAddr(ip, port))
        catch err
            fallback || error("Cannot serve the Dash app on port $port: $(sprint(showerror, err)). ",
                              "Pick another `port` or stop whatever uses it.")
        end
    end
    p, server = Sockets.listenany(ip, UInt16(NOTEBOOK_DEFAULT_PORT))
    return Int(p), server
end

"""
    start_server(app::DashApp; host = "127.0.0.1", port = nothing, server_url = nothing,
                 restart = false) -> NotebookServer

Serve `app` from a background task and return immediately (`run_server` blocks). The server
answers on `http://host:port` and its address is available as `notebook_url(app)`.

`port` defaults to `ENV["DASH_PORT"]` if set, else the first free port from 8050. There is one
server per app and port:

- the same app already served (and unchanged: same layout object and number of callbacks) is
  reused, unless `restart = true`; a changed app is restarted on the same port;
- an explicit `port` that is held by another of our servers replaces it; a port held by a
  foreign process is an error;
- in Pluto, a cell that produces a new app on re-run replaces the server its previous run
  started, on the same port, instead of leaking one per run.

While served, `app.config.requests_pathname_prefix` is rewritten to match the (proxied) URL, see
[`notebook_urls`](@ref); `stop_server` restores it.
"""
function start_server(app::DashApp;
                      host::AbstractString = get(ENV, "DASH_HOST", "127.0.0.1"),
                      port::Union{Integer, Nothing} = nothing,
                      server_url = nothing,
                      restart::Bool = false,
                      slot = nothing)
    host = String(host)
    lock(NOTEBOOK_LOCK) do
        requested = port === nothing ? _env_port() : Int(port)
        slot = requested === nothing && slot === nothing ? notebook_slot() : slot
        fp = _fingerprint(app)

        if !restart
            for ns in values(NOTEBOOK_SERVERS)
                if ns.app === app && ns.host == host && (requested === nothing || ns.port == requested) &&
                   isopen(ns.server) && ns.fingerprint == fp && server_url === nothing
                    return ns
                end
            end
        end

        # What this call replaces; its port is reused when no port was asked for.
        victims = NotebookServer[]
        if requested !== nothing
            haskey(NOTEBOOK_SERVERS, requested) && push!(victims, NOTEBOOK_SERVERS[requested])
        else
            for ns in values(NOTEBOOK_SERVERS)
                (ns.app === app || (slot !== nothing && ns.slot == slot)) && push!(victims, ns)
            end
        end
        preferred = requested === nothing ? (isempty(victims) ? nothing : first(victims).port) : requested
        for ns in victims
            _shutdown!(ns)
        end

        port_, listener = _listen(_ip(host), preferred; fallback = requested === nothing)
        original = app.config
        try
            requests_prefix, url = notebook_urls(app, host, port_; server_url)
            served = _with_requests_prefix(original, requests_prefix)
            setfield!(app, :config, served)

            routes = get_setting(app, :routes_pathname_prefix)
            alive_path = string(routes, "_alive_", NOTEBOOK_ALIVE_TOKEN)
            dash_handler = _wrap_alive(make_handler(app), alive_path)
            serve_request = HTTP.Handlers.streamhandler(request -> fetch(Threads.@spawn dash_handler(request)))
            function stream_handler(stream)
                stream.message.context[:dash_remote] = string(first(Sockets.getpeername(stream)))
                return serve_request(stream)
            end
            http = HTTP.serve!(stream_handler, _ip(host), port_; server = listener, stream = true, verbose = -1)

            ns = NotebookServer(app, host, port_, http, original, served, url, fp, slot)
            NOTEBOOK_SERVERS[port_] = ns
            try
                _wait_alive(host, port_, alive_path)
            catch
                _shutdown!(ns)
                rethrow()
            end
            return ns
        catch
            isopen(listener) && close(listener)
            setfield!(app, :config, original)
            rethrow()
        end
    end
end

"""
    stop_server(app::DashApp) -> Int
    stop_server(port::Integer) -> Int

Stop the background server(s) of `app`, or the one on `port`, free the port and restore the
app's `requests_pathname_prefix`. Returns how many servers were stopped (`0` if none).
"""
function stop_server(app::DashApp)
    lock(NOTEBOOK_LOCK) do
        found = [ns for ns in values(NOTEBOOK_SERVERS) if ns.app === app]
        foreach(_shutdown!, found)
        return length(found)
    end
end

function stop_server(port::Integer)
    lock(NOTEBOOK_LOCK) do
        ns = get(NOTEBOOK_SERVERS, Int(port), nothing)
        ns === nothing && return 0
        _shutdown!(ns)
        return 1
    end
end

"Stop every background server started by this module. Returns how many were stopped."
function stop_all_servers()
    lock(NOTEBOOK_LOCK) do
        found = collect(values(NOTEBOOK_SERVERS))
        foreach(_shutdown!, found)
        return length(found)
    end
end

"""
    notebook_url(app::DashApp) -> Union{String, Nothing}

URL of the app's running background server (what the iframe points at), or `nothing`.
"""
function notebook_url(app::DashApp)
    lock(NOTEBOOK_LOCK) do
        for ns in values(NOTEBOOK_SERVERS)
            ns.app === app && isopen(ns.server) && return ns.url
        end
        return nothing
    end
end

# ---------------------------------------------------------------------------------------------
# Display
# ---------------------------------------------------------------------------------------------

_esc(s) = replace(string(s), "&" => "&amp;", "<" => "&lt;", ">" => "&gt;", "\"" => "&quot;", "'" => "&#39;")

function _iframe_html(url, width, height)
    return string("<iframe src=\"", _esc(url), "\" width=\"", _esc(width), "\" height=\"", _esc(height),
                  "\" frameborder=\"0\" style=\"border:0\" allowfullscreen></iframe>")
end

"""
Value returned by `jupyter_display`: renders as HTML in notebooks and as text in a terminal.
"""
struct NotebookDisplay
    url::String
    html::String
    text::String
end
Base.show(io::IO, ::MIME"text/html", d::NotebookDisplay) = print(io, d.html)
Base.show(io::IO, ::MIME"text/plain", d::NotebookDisplay) = print(io, d.text)

const NOTEBOOK_MODES = (:inline, :external, :tab, :jupyterlab, :none)

function _normalize_mode(mode)
    m = mode isa Symbol ? mode : mode isa AbstractString ? Symbol(lowercase(mode)) :
        throw(ArgumentError("`mode` must be a Symbol or String, got $(typeof(mode)): $(repr(mode))"))
    m === :_none && (m = :none)
    m in NOTEBOOK_MODES || throw(ArgumentError("Invalid mode $(repr(m)). Valid modes: $(join(map(repr, NOTEBOOK_MODES), ", "))"))
    return m
end

function _open_browser_cmd(url)
    Sys.isapple() && return `open $url`
    Sys.iswindows() && return `cmd /c start "" $url`
    return `xdg-open $url`
end

# Replaceable in tests.
function _open_browser(url)
    run(pipeline(_open_browser_cmd(url), stdout = devnull, stderr = devnull); wait = false)
    return nothing
end
const _OPEN_BROWSER = Ref{Function}(_open_browser)

"""
    jupyter_display(app::DashApp; mode = :inline, width = "100%", height = 650,
                    host = "127.0.0.1", port = nothing, server_url = nothing, restart = true)

Serve `app` in the background (see [`start_server`](@ref)) and display it. Make the call the
last expression of a notebook cell (or `display` its result); it returns the value to show.

`mode`:
- `:inline`: an `<iframe>` of `width` x `height` (`"100%"`, `650`, or any CSS size) in the cell.
- `:external`: print the link. (In Pluto it is returned as a clickable link instead.)
- `:tab`: also open the app in a new browser tab: with `window.open` from the notebook page
  (so it works with a remote kernel, but popup blockers may need the printed link) or, outside
  a notebook, with the system browser.
- `:jupyterlab`: the JupyterLab extension of Python Dash is not ported; shows `:inline`.
- `:none`: only start the server.

Unlike the implicit display of a `DashApp`, an explicit call restarts the server by default
(`restart = true`) so that callbacks defined since the last run are picked up, like re-running
`app.run()` in Python.
"""
function jupyter_display(app::DashApp;
                         mode = :inline, width = "100%", height = 650,
                         host::AbstractString = get(ENV, "DASH_HOST", "127.0.0.1"),
                         port::Union{Integer, Nothing} = nothing,
                         server_url = nothing, restart::Bool = true)
    m = _normalize_mode(mode)
    if m === :jupyterlab
        @warn "mode = :jupyterlab needs the Dash JupyterLab extension, which is not available in Dash.jl; showing the app inline" maxlog = 1
        m = :inline
    end
    ns = start_server(app; host, port, server_url, restart)
    url = ns.url
    env = notebook_environment()
    link_html = string("<p>Dash app running on <a href=\"", _esc(url), "\" target=\"_blank\">", _esc(url), "</a></p>")
    link_text = "Dash app running on $url"

    if m === :inline
        return NotebookDisplay(url, _iframe_html(url, width, height), link_text)
    elseif m === :external
        env === :pluto && return NotebookDisplay(url, link_html, link_text)
        println(link_text)
        return nothing
    elseif m === :tab
        if env === nothing
            println(link_text)
            _OPEN_BROWSER[](url)
            return nothing
        end
        script = string("<script>window.open(", _json_string(url), ")</script>")
        env === :pluto || println(link_text)
        return NotebookDisplay(url, string(link_html, script), link_text)
    end
    return nothing   # :none
end

_json_string(s) = string('"', replace(String(s), "\\" => "\\\\", "\"" => "\\\"", "<" => "\\u003c", "\n" => "\\n"), '"')

"""
    show(io, MIME"text/html"(), app::DashApp)

In a notebook (IJulia or Pluto), a cell whose value is a `DashApp` starts its background server
on first display and renders an iframe at `100% x 650`; displaying it again reuses the server
(or restarts it when the app changed). Use [`jupyter_display`](@ref) for other sizes and modes.

Outside a notebook this never starts a server: it writes a short inert placeholder.
"""
function Base.show(io::IO, ::MIME"text/html", app::DashApp)
    if notebook_environment() === nothing
        print(io, "<p><em>Dash app ", _esc(app.title), ": call <code>run_server(app)</code> to serve it, ",
              "or <code>jupyter_display(app)</code> inside a notebook.</em></p>")
        return
    end
    try
        ns = start_server(app)
        print(io, _iframe_html(ns.url, "100%", 650))
    catch err
        @error "Could not display the Dash app" exception = (err, catch_backtrace())
        print(io, "<pre style=\"color:#b00\">Could not serve the Dash app: ", _esc(sprint(showerror, err)), "</pre>")
    end
    return
end
