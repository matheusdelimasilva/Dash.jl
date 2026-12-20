# Pages mode (`make_app(pages = true)`) against the manual router: same URLs,
# same content. Needs the `ROUTER_TARGETS` pair from runtests.jl.

@testset "router parity: manual vs pages" begin
    manual = first(t for t in ROUTER_TARGETS if !t.pages)
    pages = first(t for t in ROUTER_TARGETS if t.pages)

    # The home page prints the layout timestamp and live versions; compare structure and text.
    same(a, b) = string_ids(a) == string_ids(b) && length(walk_nodes(a)) == length(walk_nodes(b)) &&
                 tree_text(a) == tree_text(b)

    @testset "same content for $(p.path)" for p in PAGES
        _, ca, ba = route(manual, p.path)
        _, cb, bb = route(pages, p.path)
        @test same(ca, cb)
        @test JSON3.write(ba) == JSON3.write(bb)
    end

    @testset "same content for URLs with a query" begin
        for (path, search) in [("/", "?greeting=hello%20world"), ("/", "?greeting=a+b&x"), ("/core", "?tab=upload"),
                               ("/core/", "?tab=upload&tab=other")]
            _, ca, ba = route(manual, path, search)
            _, cb, bb = route(pages, path, search)
            @test same(ca, cb)
            @test JSON3.write(ba) == JSON3.write(bb)
        end
    end

    @testset "same content for unknown URLs" begin
        for path in ["/does/not/exist", "/plots", "/plots/basic/extra"]
            _, ca, ba = route(manual, path)
            _, cb, bb = route(pages, path)
            @test same(ca, cb)
            @test JSON3.write(ba) == JSON3.write(bb)
        end
    end

    @testset "pages shell" begin
        layout = json_get("/_dash-layout"; base = pages.base)
        ids = string_ids(layout)
        @test allunique(ids)
        @test all(in(ids), ["_pages_location", "_pages_content", "_pages_store", "_pages_dummy", "breadcrumb",
                            "theme-select", "sidebar-collapse", "session-visits"])
        @test !("url" in ids) && !("page-content" in ids)
        mids = string_ids(json_get("/_dash-layout"; base = manual.base))
        @test "url" in mids && "page-content" in mids && !("_pages_location" in mids)
    end

    @testset "no callback listens to the removed router" begin
        for d in pages.deps
            @test !occursin("page-content", d[:output])
            @test all(i -> i[:id] != "url", d[:inputs])
        end
    end

    @testset "pages registry mirrors PAGES" begin
        registry = collect(values(DashApp.Dash.page_registry(PAGES_APP)))
        regular = filter(p -> !p["not_found_404"], registry)
        @test [p["path"] for p in regular] == [p.path for p in PAGES]
        @test [p["name"] for p in regular] == [p.name for p in PAGES]
        @test [p["order"] for p in regular] == collect(1:length(PAGES))
        @test count(p -> p["not_found_404"], registry) == 1
    end

    @testset "html head" begin
        html = String(http_get("/plots/basic"; base = pages.base).body)
        @test occursin("DashApp · /plots/basic", html)
        @test occursin("dashapp-index", html)
    end
end
