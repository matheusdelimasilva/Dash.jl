# Server-side test suite. It speaks to the app exactly as the browser's
# dash-renderer would, but without a browser. Run with:
#
#     julia --project=examples/DashApp -e 'using Pkg; Pkg.test()'
#
# The server is started with `run_server` on a local port and every check goes
# through the HTTP protocol the renderer uses (`/_dash-layout`,
# `/_dash-dependencies`, `/_dash-update-component`, assets and component
# suites). Nothing depends on Dash.jl internals, so the same suite can be run
# against a replacement implementation.

using Test
using DashApp
using Dash
using HTTP
using JSON3
using Dates

include("helpers.jl")

const APP = make_app()
const SERVER = start_server(APP)
const DEPS = dependencies(SERVER)

# The router tests run against two servers: the default manual router, and the
# same app built in Pages mode (`make_app(pages = true)`, Dash.jl's Pages).
const PAGES_PORT = PORT + 1
const PAGES_BASE = "http://127.0.0.1:$PAGES_PORT"
const PAGES_APP = make_app(pages = true)
const PAGES_SERVER = start_server(PAGES_APP; port = PAGES_PORT)
const ROUTER_TARGETS = [
    AppTarget("manual", BASE, DEPS, false),
    AppTarget("pages", PAGES_BASE, dependencies(PAGES_SERVER; base = PAGES_BASE), true),
]

@testset "DashApp" begin
    include("test_structure.jl")
    include("test_http.jl")
    include("test_router.jl")
    include("test_router_pages.jl")
    include("test_callbacks.jl")
    include("test_pages.jl")
    include("test_known_issues.jl")
    include("test_context_cleanup.jl")
end

report_known_issues()
