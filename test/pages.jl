using Test
using Dash
using Dash: HTTP, JSON3, make_handler, HttpHelpers

function _post_pages_route(handler, pathname, search = ""; prefix = "/")
    payload = Dict(
        "output" => ".._pages_content.children..._pages_store.data..",
        "outputs" => [
            Dict("id" => "_pages_content", "property" => "children"),
            Dict("id" => "_pages_store", "property" => "data"),
        ],
        "inputs" => [
            Dict("id" => "_pages_location", "property" => "pathname", "value" => pathname),
            Dict("id" => "_pages_location", "property" => "search", "value" => search),
        ],
        "state" => Any[],
        "changedPropIds" => ["_pages_location.pathname"],
    )
    req = HTTP.Request(
        "POST",
        "$(prefix)_dash-update-component",
        ["Content-Type" => "application/json"],
        JSON3.write(payload),
    )
    resp = HttpHelpers.handle(handler, req)
    @test resp.status == 200
    return JSON3.read(String(resp.body))
end

function _extract_dash_config(html::AbstractString)
    m = match(r"<script id=\"_dash-config\" type=\"application/json\">(.*?)</script>"s, html)
    @test !isnothing(m)
    return JSON3.read(m.captures[1])
end

@testset "Dash on_error initialization" begin
    app_default = dash()
    @test app_default.on_error === nothing

    err_fn = err -> nothing
    app_with_err = dash(on_error = err_fn)
    @test app_with_err.on_error === err_fn

    err_fn2 = err -> "handled"
    app_with_err.on_error = err_fn2
    @test app_with_err.on_error === err_fn2

    app_with_err.on_error = nothing
    @test app_with_err.on_error === nothing
end

@testset "Opt-in Pages and manual router compatibility" begin
    manual_app = dash()
    @test manual_app.use_pages == false
    @test isempty(page_registry(manual_app))
    @test_throws ErrorException register_page!(manual_app, "/"; layout = html_div("nope"))

    manual_app.layout = html_div([
        dcc_location(id = "url", refresh = false),
        html_div(id = "manual-content"),
    ])
    callback!(manual_app, Output("manual-content", "children"), Input("url", "pathname")) do path
        html_div("manual:$(path)")
    end

    handler = make_handler(manual_app)
    resp = HttpHelpers.handle(handler, HTTP.Request("GET", "/anything"))
    @test resp.status == 200
    html = String(resp.body)
    @test occursin("<title>Dash</title>", html)
    @test !occursin("og:title", html)

    cb_payload = Dict(
        "output" => "manual-content.children",
        "outputs" => Dict("id" => "manual-content", "property" => "children"),
        "inputs" => [Dict("id" => "url", "property" => "pathname", "value" => "/custom")],
        "state" => Any[],
        "changedPropIds" => ["url.pathname"],
    )
    cb_resp = HttpHelpers.handle(
        handler,
        HTTP.Request("POST", "/_dash-update-component", ["Content-Type" => "application/json"], JSON3.write(cb_payload)),
    )
    @test cb_resp.status == 200
    cb_json = JSON3.read(String(cb_resp.body))
    @test cb_json[:response][Symbol("manual-content")][:children][:props][:children] == "manual:/custom"
end

@testset "Pages routing, variables, query kwargs, 404, redirects, meta, and per-app isolation" begin
    app = dash(
        use_pages = true,
        title = "Acme Analytics",
        description = "Default site description",
    )
    # Default layout is page_container() and immediately usable
    @test !isnothing(app.layout)

    # Second isolated app to verify per-app registry
    other_app = dash(use_pages = true)
    register_page!(other_app, "/"; layout = html_div("Other Home"), title = "Other")
    @test length(page_registry(other_app)) == 1
    @test isempty(page_registry(app))

    register_page!(
        app,
        "/";
        layout = html_div("Welcome Home", id = "home-view"),
        title = "Home <Main> & \"Co\"",
        description = "Landing & overview <page>",
    )

    register_page!(
        app,
        "/report/summary";
        layout = html_div("Static Summary", id = "summary-view"),
        title = "Report Summary",
        description = "Summary of all reports",
        redirect_from = ["/old-summary", "/v1/summary/"],
        order = 1,
    )

    register_page!(
        app,
        "/report/<id>";
        layout = (; id, tab = "overview") -> html_div("Report $(id) [$(tab)]", id = "report-view"),
        title = (; id) -> "Report $(id)",
        description = (; id, tab = "overview") -> "Viewing report $(id) on $(tab)",
        image = "https://cdn.example.com/report.png",
        order = 2,
    )

    register_page!(
        app,
        "/search";
        title = "Search",
        order = 3,
        layout = (; kwargs...) -> begin
            q = get(kwargs, :q, "")
            tags = get(kwargs, :tag, "")
            tag_str = tags isa AbstractVector ? join(tags, ",") : string(tags)
            html_div("q=$(q);tags=$(tag_str)", id = "search-view")
        end,
    )

    # Registry ordering & isolation
    @test length(page_registry(app)) == 4
    @test length(page_registry(other_app)) == 1
    @test collect(keys(page_registry(app))) == ["/report/summary", "/report/<id>", "/search", "/"]
    @test page_registry(app)["/report/<id>"]["path_template"] == "/report/<id>"
    @test page_registry(app)["/report/<id>"]["path"] == "/report/none"

    handler = make_handler(app)
    # Calling make_handler again is idempotent
    handler2 = make_handler(app)
    @test !isnothing(handler2)

    # _dash-dependencies includes routing callback + clientside title/meta callback
    deps_resp = HttpHelpers.handle(handler, HTTP.Request("GET", "/_dash-dependencies"))
    @test deps_resp.status == 200
    deps = JSON3.read(String(deps_resp.body))
    outputs = [d[:output] for d in deps]
    @test ".._pages_content.children..._pages_store.data.." in outputs
    @test "_pages_dummy.children" in outputs

    # Initial HTTP escaped title & meta for "/"
    home_resp = HttpHelpers.handle(handler, HTTP.Request("GET", "/", ["Host" => "example.test"]))
    @test home_resp.status == 200
    home_html = String(home_resp.body)
    @test occursin("<title>Home &lt;Main&gt; &amp; &quot;Co&quot;</title>", home_html)
    @test occursin("<meta name=\"description\" content=\"Landing &amp; overview &lt;page&gt;\">", home_html)
    @test occursin("<meta property=\"og:title\" content=\"Home &lt;Main&gt; &amp; &quot;Co&quot;\">", home_html)
    @test occursin("<meta property=\"twitter:url\" content=\"http://example.test/\">", home_html)
    @test occursin("document.title = data.title", home_html)

    # Auto validation_layout present in _dash-config
    cfg = _extract_dash_config(home_html)
    @test haskey(cfg, :validation_layout)
    @test cfg[:validation_layout][:type] == "Div"

    # Initial HTTP escaped title & meta for dynamic /report/<id> with XSS attempt
    xss_resp = HttpHelpers.handle(
        handler,
        HTTP.Request("GET", "/report/%3Cscript%3Ealert(1)%3C%2Fscript%3E?tab=a%26b"),
    )
    @test xss_resp.status == 200
    xss_html = String(xss_resp.body)
    @test !occursin("<title>Report <script>", xss_html)
    @test occursin("<title>Report &lt;script&gt;alert(1)&lt;/script&gt;</title>", xss_html)
    @test occursin(
        "<meta name=\"description\" content=\"Viewing report &lt;script&gt;alert(1)&lt;/script&gt; on a&amp;b\">",
        xss_html,
    )
    @test occursin("<meta property=\"og:image\" content=\"https://cdn.example.com/report.png\">", xss_html)

    # HTTP 301 redirects (exact and trailing slash)
    redir1 = HttpHelpers.handle(handler, HTTP.Request("GET", "/old-summary"))
    @test redir1.status == 301
    @test HTTP.header(redir1, "Location") == "/report/summary"

    redir2 = HttpHelpers.handle(handler, HTTP.Request("GET", "/v1/summary/"))
    @test redir2.status == 301
    @test HTTP.header(redir2, "Location") == "/report/summary"

    # Callback routing: static precedence over template
    r_summary = _post_pages_route(handler, "/report/summary")
    @test r_summary[:response][:_pages_content][:children][:props][:children] == "Static Summary"
    @test r_summary[:response][:_pages_store][:data][:title] == "Report Summary"
    @test r_summary[:response][:_pages_store][:data][:description] == "Summary of all reports"

    # Callback routing: path variable + query kwargs + ignored unknown query param
    r_rep = _post_pages_route(handler, "/report/42", "?tab=charts&ignored=1")
    @test r_rep[:response][:_pages_content][:children][:props][:children] == "Report 42 [charts]"
    @test r_rep[:response][:_pages_store][:data][:title] == "Report 42"
    @test r_rep[:response][:_pages_store][:data][:description] == "Viewing report 42 on charts"

    # Callback routing: percent-decoded UTF-8, spaces, newline
    r_space = _post_pages_route(handler, "/report/hello%20world")
    @test r_space[:response][:_pages_content][:children][:props][:children] == "Report hello world [overview]"
    r_jp = _post_pages_route(handler, "/report/%E6%97%A5%E6%9C%AC")
    @test r_jp[:response][:_pages_content][:children][:props][:children] == "Report 日本 [overview]"
    r_nl = _post_pages_route(handler, "/report/a%0Ab")
    @test r_nl[:response][:_pages_content][:children][:props][:children] == "Report a\nb [overview]"

    # Callback routing: multi-value query params with kwargs...
    r_search = _post_pages_route(handler, "/search", "?q=hello+dash&tag=jl&tag=web")
    @test r_search[:response][:_pages_content][:children][:props][:children] == "q=hello dash;tags=jl,web"

    # Callback routing: client-side redirect resolution
    r_redir_cb = _post_pages_route(handler, "/old-summary")
    @test r_redir_cb[:response][:_pages_content][:children][:props][:children] == "Static Summary"

    # Callback routing: default fallback 404
    r_404 = _post_pages_route(handler, "/does-not-exist")
    @test r_404[:response][:_pages_content][:children][:type] == "H1"
    @test r_404[:response][:_pages_content][:children][:props][:children] == "404 - Page not found"
    @test r_404[:response][:_pages_store][:data][:title] == "Acme Analytics"
end

@testset "Custom 404 page" begin
    app = dash(use_pages = true, title = "Site")
    register_page!(app, "/"; layout = html_div("Home"), title = "Home")
    register_page!(
        app,
        "/404";
        not_found_404 = true,
        layout = html_div("Custom Missing Page", id = "custom-404"),
        title = "Not Found!",
        description = "Nothing here",
    )

    handler = make_handler(app)
    r_404 = _post_pages_route(handler, "/missing/route")
    @test r_404[:response][:_pages_content][:children][:props][:id] == "custom-404"
    @test r_404[:response][:_pages_store][:data][:title] == "Not Found!"
    @test r_404[:response][:_pages_store][:data][:description] == "Nothing here"

    http_404 = HttpHelpers.handle(handler, HTTP.Request("GET", "/missing/route"))
    @test http_404.status == 200
    @test occursin("<title>Not Found!</title>", String(http_404.body))
end

@testset "Prefixes (requests_pathname_prefix and routes_pathname_prefix)" begin
    app = dash(
        use_pages = true,
        requests_pathname_prefix = "/proxy/app/",
        routes_pathname_prefix = "/app/",
        title = "Prefixed App",
    )
    register_page!(
        app,
        "/";
        layout = html_div("Prefixed Home"),
        title = "Prefixed Home",
    )
    register_page!(
        app,
        "/report/<id>";
        layout = (; id) -> html_div("Prefixed $(id)"),
        title = (; id) -> "Prefixed $(id)",
        redirect_from = ["/legacy"],
    )

    @test get_relative_path(app, "/") == "/proxy/app/"
    @test get_relative_path(app, "/report/7") == "/proxy/app/report/7"
    @test strip_relative_path(app, "/proxy/app/") == ""
    @test strip_relative_path(app, "/proxy/app") == ""
    @test strip_relative_path(app, "/proxy/app/report/7/") == "report/7"
    @test page_registry(app)["/"]["relative_path"] == "/proxy/app/"

    handler = make_handler(app)

    # Initial HTTP on routes_pathname_prefix
    resp_root = HttpHelpers.handle(handler, HTTP.Request("GET", "/app/"))
    @test resp_root.status == 200
    @test occursin("<title>Prefixed Home</title>", String(resp_root.body))

    resp_bare = HttpHelpers.handle(handler, HTTP.Request("GET", "/app"))
    @test resp_bare.status == 200
    @test occursin("<title>Prefixed Home</title>", String(resp_bare.body))

    resp_dyn = HttpHelpers.handle(handler, HTTP.Request("GET", "/app/report/99"))
    @test resp_dyn.status == 200
    @test occursin("<title>Prefixed 99</title>", String(resp_dyn.body))

    # Redirect uses routes_pathname_prefix for match and requests_pathname_prefix for Location
    resp_redir = HttpHelpers.handle(handler, HTTP.Request("GET", "/app/legacy"))
    @test resp_redir.status == 301
    @test HTTP.header(resp_redir, "Location") == "/proxy/app/report/none"

    # Callback uses requests_pathname_prefix pathname sent by browser dcc.Location
    r_cb = _post_pages_route(handler, "/proxy/app/report/99"; prefix = "/app/")
    @test r_cb[:response][:_pages_content][:children][:props][:children] == "Prefixed 99"
    @test r_cb[:response][:_pages_store][:data][:title] == "Prefixed 99"
end

@testset "Vector layouts and validation_layout" begin
    app = dash(use_pages = true)
    app.layout = [
        html_header("Top Bar", id = "top-bar"),
        page_container(),
    ]
    register_page!(
        app,
        "/";
        layout = [html_h1("Title", id = "vec-h1"), html_p("Body", id = "vec-p")],
        title = "Vector Home",
    )

    handler = make_handler(app)
    layout_resp = HttpHelpers.handle(handler, HTTP.Request("GET", "/_dash-layout"))
    @test layout_resp.status == 200
    layout_json = JSON3.read(String(layout_resp.body))
    @test layout_json isa AbstractVector
    @test length(layout_json) == 2
    @test layout_json[1][:props][:id] == "top-bar"

    r_home = _post_pages_route(handler, "/")
    @test r_home[:response][:_pages_content][:children] isa AbstractVector
    @test length(r_home[:response][:_pages_content][:children]) == 2

    # Explicit validation_layout is respected; suppress_callback_exceptions omits it
    app_suppressed = dash(use_pages = true, suppress_callback_exceptions = true)
    register_page!(app_suppressed, "/"; layout = html_div("Hi"))
    h_sup = make_handler(app_suppressed)
    cfg_sup = _extract_dash_config(String(HttpHelpers.handle(h_sup, HTTP.Request("GET", "/")).body))
    @test !haskey(cfg_sup, :validation_layout)

    # Missing page_container() errors clearly
    bad_app = dash(use_pages = true)
    bad_app.layout = html_div("No container")
    register_page!(bad_app, "/"; layout = html_div("Home"))
    @test_throws ErrorException make_handler(bad_app)

    # Duplicate ID in vector layout errors clearly
    dup_app = dash()
    dup_app.layout = [html_div(id = "dup"), html_div(id = "dup")]
    @test_throws ErrorException make_handler(dup_app)
end
