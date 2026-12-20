# The URL router: pathname + search -> page content and breadcrumb.
#
# Runs once per entry of `ROUTER_TARGETS` (defined in runtests.jl): the manual
# `dcc_location` router and, when the Dash.jl under test implements Pages, the
# app built with `make_app(pages = true)`. Every URL must give the same content
# and breadcrumb in both modes.

const ROUTER = "..page-content.children...breadcrumb.items.."
const PAGES_ROUTER = ".._pages_content.children..._pages_store.data.."

"""
    route(target, pathname, search = "") -> (status, content, crumbs)

Navigate to `pathname`/`search` the way dash-renderer would. With the manual router
one callback returns both outputs; with Pages the content comes from the Pages
callback and the breadcrumb from its own callback on `_pages_location`.
"""
function route(target::AppTarget, pathname, search = "")
    kw = (base = target.base, deps = target.deps)
    if !target.pages
        status, r = callback(ROUTER; inputs = Dict("url.pathname" => pathname, "url.search" => search), kw...)
        status == 200 || return status, nothing, nothing
        return status, resp(r, "page-content", "children"), resp(r, "breadcrumb", "items")
    end
    loc = Dict("_pages_location.pathname" => pathname, "_pages_location.search" => search)
    status, r = callback(PAGES_ROUTER; inputs = loc, kw...)
    status == 200 || return status, nothing, nothing
    status_b, rb = callback("breadcrumb.items"; inputs = loc, kw...)
    status_b == 200 || return status_b, nothing, nothing
    return status, resp(r, "_pages_content", "children"), resp(rb, "breadcrumb", "items")
end

@testset "router ($(target.name))" for target in ROUTER_TARGETS
    @testset "renders $(p.path)" for p in PAGES
        status, content, crumbs = route(target, p.path)
        @test status == 200
        nodes = walk_nodes(content)
        @test length(nodes) > 10
        @test !occursin("No page at", tree_text(content))
        @test crumbs[1][:label] == "Home"
        p.path == "/" || @test crumbs[end][:label] == p.name
    end

    @testset "404" begin
        status, content, crumbs = route(target, "/does/not/exist")
        @test status == 200
        @test content[:props][:id] == "not-found"
        @test occursin("/does/not/exist", JSON3.write(content))
        @test crumbs[end][:label] == "Not found"
    end

    @testset "trailing slash and nothing" begin
        _, a, _ = route(target, "/plots/basic/")
        _, b, _ = route(target, "/plots/basic")
        @test string_ids(a) == string_ids(b)
        status, content, _ = route(target, nothing, nothing)
        @test status == 200
        @test "home-versions" in string_ids(content)
    end

    @testset "query string" begin
        _, content, _ = route(target, "/", "?greeting=hello%20world")
        alert = first(n for n in walk_nodes(content) if get(n[:props], :id, nothing) == "home-greeting")
        @test occursin("hello world", tree_text(alert))

        _, content, _ = route(target, "/core", "?tab=upload")
        tabs = first(n for n in walk_nodes(content) if get(n[:props], :id, nothing) == "cc-tabs")
        @test tabs[:props][:value] == "upload"
    end
end
