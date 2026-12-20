# Standalone test of src/notebook.jl (notebook integration).
#   julia --project=. vendor/DashNext.jl/test/notebook.jl
using Test
using Dash
# The root project has no direct HTTP/Sockets deps: go through Dash.
const HTTP = Dash.HTTP
const Sockets = Dash.Sockets

@assert isdefined(Dash, :jupyter_display)

const ND = Dash   # everything lives in the Dash module until src/Dash.jl exports it

function make_app(text = "hello")
    app = dash()
    app.layout = html_div(id = "root", children = text)
    return app
end

port_of(url) = parse(Int, match(r":(\d+)/", url).captures[1])
iframe_src(html) = match(r"<iframe src=\"([^\"]+)\"", html).captures[1]
html_of(x) = sprint(show, MIME("text/html"), x)
get_status(url) = HTTP.get(url; retry = false, status_exception = false, readtimeout = 10).status
port_free(port) = try close(Sockets.listen(Sockets.localhost, port)); true catch; false end
function capture_stdout(f)
    path, io = mktemp()
    result = redirect_stdout(io) do
        f()
    end
    close(io)
    return result, read(path, String)
end

const SAVED_ENV = Dict(k => get(ENV, k, nothing) for k in
    ("DASH_PORT", "DASH_HOST", "DASH_NOTEBOOK", "JUPYTERHUB_SERVICE_PREFIX", "JUPYTERHUB_HOST",
     "DASH_JUPYTER_BASE_URL", "DASH_DOMAIN_BASE"))
function clean_env!()
    for k in keys(SAVED_ENV)
        delete!(ENV, k)
    end
end
clean_env!()

@testset "notebook integration" begin

@testset "plain context starts nothing" begin
    @test ND.notebook_environment() === nothing
    app = make_app()
    out = html_of(app)
    @test !occursin("<iframe", out)
    @test occursin("run_server", out)
    @test isempty(ND.NOTEBOOK_SERVERS)
    @test ND.notebook_url(app) === nothing

    # IJulia loaded but no kernel running (e.g. `using IJulia` in the REPL)
    @eval Main module IJulia
        inited = false
    end
    @test ND.notebook_environment() === nothing
    @test !occursin("<iframe", html_of(app))
    @test isempty(ND.NOTEBOOK_SERVERS)

    ENV["DASH_NOTEBOOK"] = "1"
    @test ND.notebook_environment() === :notebook
    ENV["DASH_NOTEBOOK"] = "0"
    Main.IJulia.inited = true
    @test ND.notebook_environment() === nothing      # explicit off wins
    delete!(ENV, "DASH_NOTEBOOK")
    @test ND.notebook_environment() === :ijulia
    Main.IJulia.inited = false
end

@testset "IJulia: show serves lazily and reuses" begin
    Main.IJulia.inited = true
    app = make_app()
    @test isempty(ND.NOTEBOOK_SERVERS)
    out = html_of(app)
    src = iframe_src(out)
    @test occursin("width=\"100%\"", out) && occursin("height=\"650\"", out)
    @test startswith(src, "http://127.0.0.1:")
    port = port_of(src)
    @test port >= ND.NOTEBOOK_DEFAULT_PORT
    @test get_status(src) == 200
    @test occursin("hello", String(HTTP.get(src * "_dash-layout").body))
    @test get_status(string("http://127.0.0.1:", port, "/_alive_", ND.NOTEBOOK_ALIVE_TOKEN)) == 200
    @test String(HTTP.get(string("http://127.0.0.1:", port, "/_alive_", ND.NOTEBOOK_ALIVE_TOKEN)).body) == "Alive"
    @test String(HTTP.get(string("http://127.0.0.1:", port, "/_alive_wrong")).body) != "Alive"   # wrong token: falls through to the SPA index
    @test ND.notebook_url(app) == src

    # re-display: same server, same port, no new one
    ns = first(values(ND.NOTEBOOK_SERVERS))
    @test iframe_src(html_of(app)) == src
    @test length(ND.NOTEBOOK_SERVERS) == 1
    @test first(values(ND.NOTEBOOK_SERVERS)) === ns

    # app changed (new callback): restarted on the same port, still one server
    callback!(app, Output("root", "children"), Input("root", "id")) do id
        "x"
    end
    @test iframe_src(html_of(app)) == src
    @test length(ND.NOTEBOOK_SERVERS) == 1
    @test first(values(ND.NOTEBOOK_SERVERS)) !== ns
    @test get_status(src) == 200
    @test occursin("_dash-update-component", String(HTTP.get(src * "_dash-dependencies").body)) ||
          occursin("root", String(HTTP.get(src * "_dash-dependencies").body))

    # stop frees the port and restores the config
    @test ND.stop_server(app) == 1
    @test ND.stop_server(app) == 0
    @test isempty(ND.NOTEBOOK_SERVERS)
    @test port_free(port)
    @test_throws Exception HTTP.get(src; retry = false, status_exception = false, connect_timeout = 2)
    @test ND.notebook_url(app) === nothing
end

@testset "explicit ports: replace, one server per port, foreign ports" begin
    a, b = make_app("a"), make_app("b")
    ENV["DASH_PORT"] = string(let (p, s) = Sockets.listenany(Sockets.localhost, 18050); close(s); p end)
    port = parse(Int, ENV["DASH_PORT"])
    src_a = iframe_src(html_of(a))
    @test port_of(src_a) == port
    # another app on the same port replaces the first
    src_b = iframe_src(html_of(b))
    @test port_of(src_b) == port
    @test length(ND.NOTEBOOK_SERVERS) == 1
    @test occursin("b", String(HTTP.get(src_b * "_dash-layout").body))
    @test ND.notebook_url(a) === nothing
    @test ND.stop_server(port) == 1
    @test port_free(port)
    delete!(ENV, "DASH_PORT")

    # a port held by a foreign process is an error, nothing leaks, config untouched
    blocker = Sockets.listen(Sockets.localhost, port)
    cfg = a.config
    @test_throws ErrorException ND.start_server(a; port = port)
    @test isempty(ND.NOTEBOOK_SERVERS)
    @test a.config === cfg
    close(blocker)

    # two apps on different explicit ports coexist
    p1 = port; p2 = port + 1
    ND.start_server(a; port = p1); ND.start_server(b; port = p2)
    @test sort(collect(keys(ND.NOTEBOOK_SERVERS))) == [p1, p2]
    @test ND.stop_all_servers() == 2
    @test port_free(p1) && port_free(p2)
end

@testset "proxy prefix from environment" begin
    app = make_app()
    # pure URL logic
    @test ND.notebook_proxy_base() === nothing
    @test ND.notebook_urls(app, "127.0.0.1", 8050) == ("/", "http://127.0.0.1:8050/")
    @test ND.notebook_urls(app, "0.0.0.0", 8050)[2] == "http://127.0.0.1:8050/"
    @test ND.notebook_urls(app, "127.0.0.1", 8050; server_url = "https://x.org/") == ("/", "https://x.org/")
    @test ND.notebook_urls(app, "h", 1; proxy_base = "/user/alice") == ("/user/alice/proxy/1/", "/user/alice/proxy/1/")

    ENV["JUPYTERHUB_SERVICE_PREFIX"] = "/user/alice/"
    @test ND.notebook_proxy_base() == "/user/alice"
    @test ND.notebook_urls(app, "127.0.0.1", 8051) == ("/user/alice/proxy/8051/", "/user/alice/proxy/8051/")
    ENV["JUPYTERHUB_HOST"] = "https://hub.example.org/"
    @test ND.notebook_urls(app, "127.0.0.1", 8051)[2] == "https://hub.example.org/user/alice/proxy/8051/"
    delete!(ENV, "JUPYTERHUB_HOST")
    ENV["JUPYTERHUB_SERVICE_PREFIX"] = "/"
    @test ND.notebook_proxy_base() == ""
    @test ND.notebook_urls(app, "127.0.0.1", 8051)[1] == "/proxy/8051/"
    delete!(ENV, "JUPYTERHUB_SERVICE_PREFIX")
    ENV["DASH_JUPYTER_BASE_URL"] = "jupyter"
    @test ND.notebook_urls(app, "127.0.0.1", 8051)[1] == "/jupyter/proxy/8051/"
    delete!(ENV, "DASH_JUPYTER_BASE_URL")
    ENV["DASH_DOMAIN_BASE"] = "apps.example.com"
    @test ND.notebook_urls(app, "127.0.0.1", 8051)[2] == "https://apps.example.com/"
    delete!(ENV, "DASH_DOMAIN_BASE")

    # app-defined prefix with {port}, as Python formats it; routes prefix stays under the proxy
    custom = dash(requests_pathname_prefix = "/pre/{port}/", routes_pathname_prefix = "/")
    @test ND.notebook_urls(custom, "127.0.0.1", 8052)[1] == "/pre/8052/"
    routed = dash(url_base_pathname = "/sub/")
    @test ND.notebook_urls(routed, "h", 7; proxy_base = "/u")[1] == "/u/proxy/7/sub/"

    # end to end: served index tells the browser the proxied prefix; stop restores config
    ENV["JUPYTERHUB_SERVICE_PREFIX"] = "/user/alice/"
    original = app.config
    ns = ND.start_server(app)
    @test ns.url == "/user/alice/proxy/$(ns.port)/"
    @test app.config.requests_pathname_prefix == "/user/alice/proxy/$(ns.port)/"
    index = String(HTTP.get("http://127.0.0.1:$(ns.port)/").body)
    @test occursin("\"requests_pathname_prefix\":\"/user/alice/proxy/$(ns.port)/\"", index)
    @test occursin("/user/alice/proxy/$(ns.port)/_dash-component-suites/", index)
    @test occursin("\"/user/alice/proxy/$(ns.port)/_dash-component-suites/", index) || occursin("src=\"/user/alice/proxy/$(ns.port)/", index)
    @test iframe_src(html_of(app)) == ns.url
    ND.stop_server(app)
    @test app.config === original
    @test app.config.requests_pathname_prefix == "/"
    delete!(ENV, "JUPYTERHUB_SERVICE_PREFIX")
end

@testset "jupyter_display modes" begin
    app = make_app()
    v = ND.jupyter_display(app; width = 800, height = "50vh")
    @test v isa ND.NotebookDisplay
    h = html_of(v)
    @test occursin("width=\"800\"", h) && occursin("height=\"50vh\"", h)
    @test get_status(iframe_src(h)) == 200
    @test occursin("Dash app running on", sprint(show, MIME("text/plain"), v))
    ns = first(values(ND.NOTEBOOK_SERVERS))

    # explicit calls restart by default, keep the port; restart = false reuses
    ND.jupyter_display(app)
    ns2 = first(values(ND.NOTEBOOK_SERVERS))
    @test ns2 !== ns && ns2.port == ns.port && length(ND.NOTEBOOK_SERVERS) == 1
    ND.jupyter_display(app; restart = false)
    @test first(values(ND.NOTEBOOK_SERVERS)) === ns2

    # explicit port
    port = let (p, s) = Sockets.listenany(Sockets.localhost, 18100); close(s); p end
    v = ND.jupyter_display(app; port = port)
    @test port_of(v.url) == port
    @test length(ND.NOTEBOOK_SERVERS) == 2     # one server per app and port
    ND.stop_all_servers()

    # external: prints the link, returns nothing
    r, out = capture_stdout() do
        ND.jupyter_display(app; mode = :external)
    end
    @test r === nothing
    @test occursin("Dash app running on http://127.0.0.1:", out)
    @test get_status(strip(replace(out, "Dash app running on" => ""))) == 200

    # tab in a notebook: window.open script; outside a notebook: system browser
    r, out = capture_stdout() do
        ND.jupyter_display(app; mode = "TAB")
    end
    @test r isa ND.NotebookDisplay && occursin("window.open(", html_of(r)) && occursin("Dash app running on", out)
    opened = String[]
    old = ND._OPEN_BROWSER[]
    ND._OPEN_BROWSER[] = url -> push!(opened, url)
    Main.IJulia.inited = false
    r, out = capture_stdout() do
        ND.jupyter_display(app; mode = :tab)
    end
    @test r === nothing && length(opened) == 1 && startswith(opened[1], "http://127.0.0.1:")
    Main.IJulia.inited = true
    ND._OPEN_BROWSER[] = old

    # :none starts only the server; :jupyterlab degrades to inline; bad modes are errors
    @test ND.jupyter_display(app; mode = :none) === nothing
    @test ND.notebook_url(app) !== nothing
    v = @test_logs (:warn, r"JupyterLab") ND.jupyter_display(app; mode = :jupyterlab)
    @test occursin("<iframe", html_of(v))
    @test_throws ArgumentError ND.jupyter_display(app; mode = :popup)
    @test_throws ArgumentError ND.jupyter_display(app; mode = 3)
    ND.stop_all_servers()
    @test isempty(ND.NOTEBOOK_SERVERS)
end

@testset "Pluto: reactive re-runs replace the server" begin
    @eval Main module PlutoRunner
        const currently_running_cell_id = Ref(Base.UUID(0))
    end
    @test ND.notebook_environment() === :pluto
    cell1 = Base.UUID(1); cell2 = Base.UUID(2)
    Main.PlutoRunner.currently_running_cell_id[] = cell1
    @test ND.notebook_slot() == cell1

    src1 = iframe_src(html_of(make_app("run1")))
    port = port_of(src1)
    @test get_status(src1) == 200
    # cell re-run: a brand new app object, same cell -> old server gone, same port, one server
    for i in 2:4
        src = iframe_src(html_of(make_app("run$i")))
        @test port_of(src) == port
        @test length(ND.NOTEBOOK_SERVERS) == 1
        @test occursin("run$i", String(HTTP.get(src * "_dash-layout").body))
    end
    # a different cell gets its own server
    Main.PlutoRunner.currently_running_cell_id[] = cell2
    src_other = iframe_src(html_of(make_app("other")))
    @test port_of(src_other) != port
    @test length(ND.NOTEBOOK_SERVERS) == 2
    # re-running cell 1 leaves cell 2 alone
    Main.PlutoRunner.currently_running_cell_id[] = cell1
    html_of(make_app("run5"))
    @test length(ND.NOTEBOOK_SERVERS) == 2
    @test get_status(src_other) == 200

    # external mode returns a link value in Pluto (stdout goes to logs there)
    r, out = capture_stdout() do
        ND.jupyter_display(make_app("ext"); mode = :external)
    end
    @test r isa ND.NotebookDisplay && occursin("<a href=", html_of(r)) && isempty(out)

    ND.stop_all_servers()
    @test isempty(ND.NOTEBOOK_SERVERS)
    @test port_free(port)
end

end  # outer testset

clean_env!()
for (k, v) in SAVED_ENV
    v === nothing || (ENV[k] = v)
end
