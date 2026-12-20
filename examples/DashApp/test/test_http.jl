# HTTP-level checks: index page, layout, dependencies, assets and JS bundles.

@testset "http" begin
    index = http_get("/")
    html = String(index.body)

    @testset "index page" begin
        @test index.status == 200
        @test occursin("text/html", HTTP.header(index, "Content-Type"))
        @test occursin("dashapp-index", html)                         # custom index_string
        @test occursin("<title>DashApp: Dash.jl test bench</title>", html)  # app.title
        @test occursin("Dash.jl backwards-compatibility test app", html) # meta_tags
        @test occursin("bootstrap@5", html)                           # external_stylesheets
        @test occursin("bootstrap-icons", html)
        @test occursin("/assets/style.css", html)                     # assets auto-loaded
        @test occursin("/assets/clientside.js", html)
        @test !occursin("_vendor", html)                              # assets_ignore
        @test occursin("_dash-config", html)
        @test occursin("dash_clientside", html)                       # inline clientside callbacks
        @test occursin("\"update_title\":\"Loading…\"", html) || occursin("Loading", html)
    end

    @testset "every page path serves the index ($path)" for path in
            [[p.path for p in PAGES]; ["/plots/basic/", "/does/not/exist", "/core?tab=upload"]]
        r = http_get(path)
        @test r.status == 200
        @test occursin("dashapp-index", String(r.body))
    end

    @testset "_dash-layout" begin
        r = http_get("/_dash-layout")
        @test r.status == 200
        layout = JSON3.read(String(r.body))
        @test layout[:type] == "Div"
        @test layout[:props][:id] == "app-root"
        ids = string_ids(layout)
        @test all(in(ids), ["url", "page-content", "theme-select", "theme-link", "breadcrumb", "sidebar-collapse"])
        # function layout: evaluated on every request
        t1 = first(n for n in walk_nodes(layout) if get(n[:props], :id, nothing) == "layout-generated-at")[:props][:children]
        sleep(0.01)
        layout2 = json_get("/_dash-layout")
        t2 = first(n for n in walk_nodes(layout2) if get(n[:props], :id, nothing) == "layout-generated-at")[:props][:children]
        @test t1 != t2
    end

    @testset "_dash-dependencies" begin
        @test DEPS isa AbstractVector
        @test all(d -> haskey(d, :output) && haskey(d, :inputs) && haskey(d, :state), DEPS)
        router = find_dep("..page-content.children...breadcrumb.items..")
        @test [dep_key(i) for i in router[:inputs]] == ["url.pathname", "url.search"]
    end

    @testset "assets" begin
        for (file, needle) in [("style.css", ".sidebar"), ("clientside.js", "reverse_and_length"),
                               ("logo.svg", "<svg"), ("logo.png", "PNG"), ("slide1.png", "PNG")]
            r = http_get("/assets/$file")
            @test r.status == 200
            @test occursin(needle, String(copy(r.body)))
        end
        @test occursin("text/css", HTTP.header(http_get("/assets/style.css"), "Content-Type"))
        @test occursin("javascript", HTTP.header(http_get("/assets/clientside.js"), "Content-Type"))
        @test http_get("/assets/does-not-exist.css").status == 404
        @test http_get("/_favicon.ico").status == 200
    end

    @testset "component suites referenced by the index" begin
        scripts = [m.captures[1] for m in eachmatch(r"<script src=\"([^\"]+)\"", html)]
        local_scripts = filter(s -> startswith(s, "/"), scripts)
        @test length(local_scripts) >= 5
        @test any(s -> occursin("dash_core_components", s), local_scripts)
        @test any(s -> occursin("dash_html_components", s), local_scripts)
        @test any(s -> occursin("dash_table", s), local_scripts)
        @test any(s -> occursin("dash_bootstrap_components", s), local_scripts)
        @test any(s -> occursin("dash_renderer", s), local_scripts)
        for s in local_scripts
            r = http_get(s)
            @test r.status == 200
            @test length(r.body) > 100
        end
    end

    @testset "compression" begin
        r = HTTP.get(BASE * "/_dash-layout", ["Accept-Encoding" => "gzip"]; decompress = false, status_exception = false)
        @test r.status == 200
        @test HTTP.header(r, "Content-Encoding") == "gzip"
    end
end
