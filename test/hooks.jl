using Test
using Dash
using Dash: HTTP, JSON3, make_handler, HttpHelpers

function _req(handler, method, target; body = "", headers = ["Content-Type" => "application/json"])
    return HttpHelpers.handle(handler, HTTP.Request(method, target, headers, body))
end
_get(handler, target) = _req(handler, "GET", target)
_text(resp) = String(copy(resp.body))

function _app(; kwargs...)
    app = dash(; kwargs...)
    app.layout = html_div(id = "root", children = "hello")
    return app
end

function _layout_json(handler; prefix = "/")
    resp = _get(handler, "$(prefix)_dash-layout")
    @test resp.status == 200
    return JSON3.read(_text(resp))
end

@testset "Hooks" begin
    Dash.Hooks.clear!()

    @testset "layout hooks: wrap, order, function layouts, no duplication" begin
        Dash.Hooks.clear!()
        Dash.Hooks.layout(priority = 1) do layout
            html_div([layout, html_footer("x")], id = "outer")
        end
        Dash.Hooks.layout(priority = 5) do layout       # runs first (higher priority)
            html_div(layout, id = "inner")
        end
        handler = make_handler(_app())
        layout = _layout_json(handler)
        @test layout.props.id == "outer"
        @test layout.props.children[1].props.id == "inner"
        @test layout.props.children[1].props.children.props.id == "root"
        @test layout.props.children[2].type == "Footer"

        # Building twice, and asking twice, never wraps twice.
        app = _app()
        h1 = make_handler(app)
        h2 = make_handler(app)
        for h in (h1, h2, h1)
            l = _layout_json(h)
            @test l.props.id == "outer"
            @test l.props.children[1].props.id == "inner"
            @test l.props.children[1].props.children.props.id == "root"
        end

        # Function layouts are resolved, then wrapped.
        fapp = dash()
        fapp.layout = () -> html_div(id = "fn-root")
        l = _layout_json(make_handler(fapp))
        @test l.props.id == "outer"
        @test l.props.children[1].props.children.props.id == "fn-root"

        # Vector layouts are handed to the hook as a vector.
        Dash.Hooks.clear!()
        Dash.Hooks.layout() do layout
            html_div(layout, id = "wrapped-vector")
        end
        vapp = dash()
        vapp.layout = [html_div(id = "a"), html_div(id = "b")]
        l = _layout_json(make_handler(vapp))
        @test l.props.id == "wrapped-vector"
        @test length(l.props.children) == 2
    end

    @testset "default priority keeps registration order; final runs last; one final only" begin
        Dash.Hooks.clear!()
        order = String[]
        Dash.Hooks.index() do html
            push!(order, "first"); html
        end
        Dash.Hooks.index() do html
            push!(order, "second"); html
        end
        Dash.Hooks.index(priority = 10) do html
            push!(order, "high"); html
        end
        Dash.Hooks.index(final = true) do html
            push!(order, "final"); html
        end
        @test_throws Dash.Hooks.HookError Dash.Hooks.index(final = true) do html
            html
        end
        make_handler(_app())
        @test order == ["high", "first", "second", "final"]
        @test length(Dash.Hooks.get_hooks(:index)) == 4
        Dash.Hooks.clear!()
        @test isempty(Dash.Hooks.get_hooks(:index))
    end

    @testset "index hooks transform the final HTML" begin
        Dash.Hooks.clear!()
        Dash.Hooks.index() do html
            replace(html, "<head>" => "<head><!-- hooked -->")
        end
        handler = make_handler(_app())
        resp = _get(handler, "/")
        @test resp.status == 200
        @test occursin("<!-- hooked -->", _text(resp))
        @test count("<!-- hooked -->", _text(resp)) == 1
        # Rebuilding the handler for the same app stays idempotent
        app = _app()
        make_handler(app)
        @test count("<!-- hooked -->", _text(_get(make_handler(app), "/"))) == 1
    end

    @testset "script and stylesheet hooks" begin
        Dash.Hooks.clear!()
        Dash.Hooks.script(["https://cdn.example.com/a.js", Dict("src" => "https://cdn.example.com/b.js", "defer" => "defer")])
        Dash.Hooks.stylesheet("https://cdn.example.com/a.css")
        app = _app()
        make_handler(app)
        html = _text(_get(make_handler(app), "/"))
        @test count("https://cdn.example.com/a.js", html) == 1
        @test occursin("https://cdn.example.com/b.js", html)
        @test occursin("defer", html)
        @test count("https://cdn.example.com/a.css", html) == 1
        @test occursin("""<link rel="stylesheet" href="https://cdn.example.com/a.css">""", html)
        # an app built without the hooks is unaffected afterwards
        Dash.Hooks.clear!()
        @test !occursin("cdn.example.com", _text(_get(make_handler(_app()), "/")))
    end

    @testset "route hooks" begin
        Dash.Hooks.clear!()
        Dash.Hooks.route(name = "ping") do request
            "pong"
        end
        Dash.Hooks.route(name = "data", methods = ["GET", "POST"]) do request
            Dict("method" => request.method)
        end
        Dash.Hooks.route(name = "status") do request, app
            HTTP.Response(418, ["Content-Type" => "text/plain"], body = "teapot $(app.title)")
        end
        Dash.Hooks.route(name = "/abs/path", prefix = false) do request
            nothing
        end
        item_route(request; id) = (id = id,)
        Dash.Hooks.route(item_route, name = "items/<id>")
        function named_route(request)
            return "named"
        end
        Dash.Hooks.route(named_route)
        @test_throws Dash.Hooks.HookError Dash.Hooks.route(request -> "x")

        app = _app(routes_pathname_prefix = "/app/", requests_pathname_prefix = "/app/", title = "T")
        handler = make_handler(app)
        make_handler(app) # twice, to prove nothing breaks
        r = _get(handler, "/app/ping")
        @test r.status == 200 && _text(r) == "pong"
        @test HTTP.header(r, "Content-Type") == "text/html; charset=utf-8"
        @test JSON3.read(_text(_get(handler, "/app/data"))).method == "GET"
        @test JSON3.read(_text(_req(handler, "POST", "/app/data"))).method == "POST"
        # other methods never reach the hook (the catch-all serves the index page)
        @test !occursin("method", _text(_req(handler, "PUT", "/app/data")))
        @test _get(handler, "/app/status").status == 418
        @test _text(_get(handler, "/app/status")) == "teapot T"
        @test _get(handler, "/abs/path").status == 204
        @test JSON3.read(_text(_get(handler, "/app/items/42"))).id == "42"
        @test _text(_get(handler, "/app/named_route")) == "named"
        # the path is not served outside the prefix
        @test _get(handler, "/ping").status != 200 || _text(_get(handler, "/ping")) != "pong"

        # Custom string prefix
        Dash.Hooks.clear!()
        Dash.Hooks.route(name = "custom", prefix = "/extra/") do request
            "custom"
        end
        @test _text(_get(make_handler(_app()), "/extra/custom")) == "custom"
    end

    @testset "setup hooks run once per app" begin
        Dash.Hooks.clear!()
        seen = Any[]
        Dash.Hooks.setup() do app
            push!(seen, app)
            app.title = "From setup"
        end
        app = _app()
        make_handler(app); make_handler(app)
        @test length(seen) == 1 && seen[1] === app
        @test app.title == "From setup"
        app2 = _app()
        make_handler(app2)
        @test length(seen) == 2
    end

    @testset "error hooks are the fallback on_error" begin
        Dash.Hooks.clear!()
        calls = Any[]
        Dash.Hooks.error() do err
            push!(calls, err)
            nothing
        end
        Dash.Hooks.error() do err
            "handled: $(sprint(showerror, err))"
        end
        app = _app()
        @test app.on_error === nothing
        make_handler(app)
        @test app.on_error isa Function
        installed = app.on_error
        @test installed(ErrorException("boom")) == "handled: boom"
        @test length(calls) == 1
        make_handler(app)                 # rebuild: still a single level of wrapping
        @test installed(ErrorException("x")) == "handled: x"
        @test length(calls) == 2

        # A user-provided handler wins
        user = err -> "mine"
        app2 = _app(on_error = user)
        make_handler(app2)
        @test app2.on_error === user
        app2.on_error = nothing

        # End to end through a callback
        app3 = _app()
        app3.layout = html_div([html_div(id = "in"), html_div(id = "out")])
        callback!(app3, Output("out", "children"), Input("in", "children")) do v
            error("kaboom")
        end
        handler = make_handler(app3)
        payload = Dict(
            "output" => "out.children", "outputs" => Dict("id" => "out", "property" => "children"),
            "inputs" => [Dict("id" => "in", "property" => "children", "value" => "x")],
            "changedPropIds" => ["in.children"],
        )
        resp = _req(handler, "POST", "/_dash-update-component"; body = JSON3.write(payload))
        @test resp.status == 200
        @test occursin("handled: kaboom", _text(resp))
    end

    @testset "callback hooks register once on every app" begin
        Dash.Hooks.clear!()
        Dash.Hooks.callback(Output("out", "children"), Input("in", "value"); prevent_initial_call = true) do v
            "hooked: $(v)"
        end
        Dash.Hooks.clientside_callback("function(v) { return v; }", Output("cs-out", "children"), Input("in", "value"))
        for _ in 1:2
            app = dash()
            app.layout = html_div([dcc_input(id = "in"), html_div(id = "out"), html_div(id = "cs-out")])
            handler = make_handler(app)
            make_handler(app)
            @test length(app.callbacks) == 2
            @test haskey(app.callbacks, Symbol("out.children"))
            @test app.callbacks[Symbol("out.children")].prevent_initial_call == true
            deps = JSON3.read(_text(_get(handler, "/_dash-dependencies")))
            @test length(deps) == 2
            payload = Dict(
                "output" => "out.children", "outputs" => Dict("id" => "out", "property" => "children"),
                "inputs" => [Dict("id" => "in", "property" => "value", "value" => "hi")],
                "changedPropIds" => ["in.value"],
            )
            resp = _req(handler, "POST", "/_dash-update-component"; body = JSON3.write(payload))
            @test resp.status == 200
            @test JSON3.read(_text(resp)).response[Symbol("out")].children == "hooked: hi"
        end
    end

    @testset "devtool hooks" begin
        Dash.Hooks.clear!()
        Dash.Hooks.devtool("my_ns", "MyTool"; props = () -> Dict("n" => 1), position = "left")
        @test_throws Dash.Hooks.HookError Dash.Hooks.devtool("x", "Y"; position = "top")
        app = _app()
        enable_dev_tools!(app; debug = true, dev_tools_hot_reload = false)
        html = _text(_get(make_handler(app), "/"))
        cfg = JSON3.read(match(r"<script id=\"_dash-config\" type=\"application/json\">(.*?)</script>"s, html).captures[1])
        @test length(cfg.dev_tools) == 1
        @test cfg.dev_tools[1].namespace == "my_ns"
        @test cfg.dev_tools[1].type == "MyTool"
        @test cfg.dev_tools[1].props.n == 1
        @test cfg.dev_tools[1].position == "left"
        # no dev tools ui, no entries
        html = _text(_get(make_handler(_app()), "/"))
        cfg = JSON3.read(match(r"<script id=\"_dash-config\" type=\"application/json\">(.*?)</script>"s, html).captures[1])
        @test !haskey(cfg, :dev_tools)
    end

    @testset "health endpoint" begin
        Dash.Hooks.clear!()
        off = make_handler(_app())
        @test _get(off, "/health").status == 404 || _text(_get(off, "/health")) != "OK"

        handler = make_handler(_app(health_endpoint = "health"))
        r = _get(handler, "/health")
        @test r.status == 200
        @test _text(r) == "OK"
        @test startswith(HTTP.header(r, "Content-Type"), "text/plain")
        @test _text(_req(handler, "POST", "/health")) != "OK"

        handler = make_handler(_app(health_endpoint = "/healthz", routes_pathname_prefix = "/app/", requests_pathname_prefix = "/app/"))
        @test _text(_get(handler, "/app/healthz")) == "OK"
        @test dash().config.health_endpoint === nothing
        @test dash(health_endpoint = "ping").config.health_endpoint == "ping"
    end

    @testset "API endpoints (_register_api_endpoint!)" begin
        Dash.Hooks.clear!()
        app = _app()
        @test Dash.Dash._register_api_endpoint!(app, "api/add", (a, b) -> a + b) == "/api/add"
        Dash.Dash._register_api_endpoint!(app, "/api/kw", (; x = 1, y = 2) -> (sum = x + y,))
        Dash.Dash._register_api_endpoint!(app, "/api/none", () -> "nothing needed")
        Dash.Dash._register_api_endpoint!(app, "/api/echo", (args...) -> collect(args))
        Dash.Dash._register_api_endpoint!(app, "/api/boom", () -> throw(ErrorException("nope")))
        @test_throws ErrorException Dash.Dash._register_api_endpoint!(app, "api/add", () -> 1)
        @test_throws ErrorException Dash.Dash._register_api_endpoint!(app, "  ", () -> 1)
        handler = make_handler(app)
        post(path, body) = _req(handler, "POST", path; body = body)

        # JSON object matching positional argument names
        r = post("/api/add", """{"b": 2, "a": 40}""")
        @test r.status == 200 && JSON3.read(_text(r)) == 42
        @test HTTP.header(r, "Content-Type") == "application/json"
        # JSON array -> positional
        @test JSON3.read(_text(post("/api/add", "[1, 2]"))) == 3
        # JSON object, keyword function
        @test JSON3.read(_text(post("/api/kw", """{"x": 10}"""))).sum == 12
        @test JSON3.read(_text(post("/api/kw", ""))).sum == 3
        @test JSON3.read(_text(post("/api/kw", "{}"))).sum == 3
        # no body
        @test JSON3.read(_text(post("/api/none", ""))) == "nothing needed"
        @test JSON3.read(_text(post("/api/none", "null"))) == "nothing needed"
        @test JSON3.read(_text(post("/api/echo", "[1, \"a\", [2, 3]]"))) == [1, "a", [2, 3]]
        # bad JSON, scalar bodies
        @test post("/api/add", "{oops").status == 400
        @test post("/api/add", "5").status == 400
        # POST only, absolute path (no routes prefix)
        @test startswith(_text(_get(handler, "/api/add")), "<!DOCTYPE") # not the API
        @test post("/api/boom", "").status == 500
        # registered under a routes prefix: still absolute
        papp = _app(routes_pathname_prefix = "/p/", requests_pathname_prefix = "/p/")
        Dash.Dash._register_api_endpoint!(papp, "api/x", () -> 1)
        @test JSON3.read(_text(_req(make_handler(papp), "POST", "/api/x"; body = "{}"))) == 1
    end

    @testset "remount" begin
        c = html_div(id = "d", children = "hi")
        r = remount(c)
        @test r isa Dash.Remounted
        j = JSON3.read(JSON3.write(r))
        @test j._dashprivate_remount === true
        @test j.type == "Div" && j.namespace == "dash_html_components"
        @test j.props.id == "d" && j.props.children == "hi"
        @test !haskey(JSON3.read(JSON3.write(c)), :_dashprivate_remount)
        @test r.id == "d"

        @test JSON3.read(JSON3.write(remount(c; key = "k1")))._dashprivate_remount == "k1"
        @test JSON3.read(JSON3.write(remount(c; key = "")))._dashprivate_remount === true
        @test JSON3.read(JSON3.write(remount(r; key = 7)))._dashprivate_remount == "7"
        @test_throws ArgumentError remount("not a component")

        # nested, and returned from a callback
        nested = JSON3.read(JSON3.write(html_div([remount(html_div(id = "inner")), html_div(id = "plain")])))
        @test nested.props.children[1]._dashprivate_remount === true
        @test !haskey(nested.props.children[2], :_dashprivate_remount)

        app = dash()
        app.layout = html_div([html_div(id = "in"), html_div(id = "box")])
        callback!(app, Output("box", "children"), Input("in", "children")) do v
            remount(dcc_dropdown(id = "dd", options = ["a", "b"]))
        end
        handler = make_handler(app)
        payload = Dict(
            "output" => "box.children", "outputs" => Dict("id" => "box", "property" => "children"),
            "inputs" => [Dict("id" => "in", "property" => "children", "value" => "x")],
            "changedPropIds" => ["in.children"],
        )
        resp = _req(handler, "POST", "/_dash-update-component"; body = JSON3.write(payload))
        @test resp.status == 200
        body = JSON3.read(_text(resp))
        @test body.response.box.children._dashprivate_remount === true
        @test body.response.box.children.props.id == "dd"
    end

    Dash.Hooks.clear!()
end
