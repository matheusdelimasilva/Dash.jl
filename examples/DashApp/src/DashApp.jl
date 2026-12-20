"""
    DashApp

A multi-page Dash.jl test application. It exercises as much of the public
surface of Dash.jl, Dash Core Components, Dash HTML Components, DashTable,
DashBootstrapComponents and PlotlyJS.jl as practical, so that a new Dash.jl
implementation can be checked for backwards compatibility against it.

Entry points:

- [`make_app`](@ref) builds a fully configured `Dash.DashApp` (no server).
- [`main`](@ref) builds the app and starts the HTTP server.
"""
module DashApp

using Dash
using DashBootstrapComponents
using PlotlyJS
using DataFrames
using Dates
using JSON3
using Random
using Statistics
import Plots
import Base64

export make_app, main, PAGES

import PlotlyKaleido  # lets Plots.jl load its PlotlyBase integration (see figure_formats.jl)

const PROJECT_ROOT = normpath(joinpath(@__DIR__, ".."))
const ASSETS_DIR = joinpath(PROJECT_ROOT, "assets")

include("data.jl")
include("components/helpers.jl")
include("components/shell.jl")

# Each page lives in its own file and registers itself into `PAGES` through
# `register_page!`. The order of inclusion is the order shown in the sidebar.
include("pages/registry.jl")
include("pages/home.jl")
include("pages/plots_basic.jl")
include("pages/plots_scientific.jl")
include("pages/plots_maps.jl")
include("pages/plots_interactive.jl")
include("pages/figure_formats.jl")
include("pages/callbacks.jl")
include("pages/core_components.jl")
include("pages/datatable.jl")
include("pages/bootstrap.jl")
include("pages/html_components.jl")
include("pages/not_found.jl")

include("router.jl")

# Plots.jl defines its plotly-backend methods when the backend is selected, so
# select it at load time rather than inside a running function (world age).
__init__() = Plots.plotly()

const INDEX_STRING = """<!DOCTYPE html>
<html lang="en">
    <head>
        {%metas%}
        <title>{%title%}</title>
        {%favicon%}
        {%css%}
    </head>
    <body>
        <!-- custom index_string marker: dashapp-index -->
        {%app_entry%}
        <footer>
            {%config%}
            {%scripts%}
            {%renderer%}
        </footer>
    </body>
</html>"""

"""
    plotlyjs_override()

Optional override of the plotly.js bundle used by `dcc_graph`, selected with
the `DASHAPP_PLOTLYJS` environment variable:

- unset: use the plotly.js bundled with Dash Core Components (the default).
- `vendor`: use `vendor/plotly.js/dist/plotly.min.js` below this directory (copy or link a bundle there),
  or the file named by `DASHAPP_PLOTLYJS_FILE`.
- an `http(s)://` URL: load plotly.js from that URL.

`dcc_graph` uses `window.Plotly` when it already exists, so loading a bundle
through `external_scripts` replaces the bundled one.
"""
function plotlyjs_override()
    choice = strip(get(ENV, "DASHAPP_PLOTLYJS", ""))
    isempty(choice) && return String[]
    if startswith(choice, "http://") || startswith(choice, "https://")
        return [String(choice)]
    elseif choice == "vendor"
        src = get(ENV, "DASHAPP_PLOTLYJS_FILE",
                  joinpath(PROJECT_ROOT, "vendor", "plotly.js", "dist", "plotly.min.js"))
        isfile(src) || error("DASHAPP_PLOTLYJS=vendor but $src does not exist")
        dest_dir = joinpath(ASSETS_DIR, "_vendor")
        mkpath(dest_dir)
        dest = joinpath(dest_dir, "plotly.min.js")
        (islink(dest) || isfile(dest)) && rm(dest)
        symlink(src, dest)
        return ["/assets/_vendor/plotly.min.js"]
    else
        error("Unsupported DASHAPP_PLOTLYJS value: $choice (use `vendor` or a URL)")
    end
end

"""
    make_app(; pages = false) -> Dash.DashApp

Build the application: configuration, layout and every callback.
No server is started, so this is safe to call from tests.

By default pages are routed by the manual `dcc_location` router in
`router.jl`. With `pages = true` the app uses the Dash Pages system instead
(`dash(use_pages = true)` and `Dash.register_page!`); every URL, page layout and
breadcrumb stays the same. Pages mode needs a Dash.jl that implements Pages.
`main` enables it with `DASHAPP_PAGES=true`.
"""
function make_app(; pages::Bool = false)
    pages_kwargs = pages ? (
        use_pages = true,
        # The 404 page shows the requested pathname, which Pages only passes to
        # layouts through an extra routing input (see `register_pages!`).
        routing_callback_inputs = Dict{Symbol,Any}(PAGES_PATHNAME_KEY => Input("_pages_location", "pathname")),
    ) : (;)
    app = dash(
        external_stylesheets = [dbc_themes.BOOTSTRAP, dbc_icons.BOOTSTRAP, dbc_icons.FONT_AWESOME],
        external_scripts = plotlyjs_override(),
        assets_folder = ASSETS_DIR,
        # `_vendor/` holds an optional plotly.js override that must not be auto-loaded.
        assets_ignore = raw"_vendor/.*",
        # Pages are rendered by a callback, so their components are not in the
        # initial layout. This is the standard setting for multi-page apps.
        suppress_callback_exceptions = true,
        meta_tags = [
            Dict("name" => "viewport", "content" => "width=device-width, initial-scale=1"),
            Dict("name" => "description", "content" => "Dash.jl backwards-compatibility test app"),
        ],
        index_string = INDEX_STRING,
        update_title = "Loading…";
        pages_kwargs...
    )
    app.title = "DashApp: Dash.jl test bench"

    # A function layout is re-evaluated on every page load (tested on the home page).
    app.layout = () -> app_shell(; pages)

    if pages
        register_pages!(app)
        register_shell_callbacks!(app; location = "_pages_location", pages = true)
    else
        register_router_callbacks!(app)
        register_shell_callbacks!(app)
    end
    for page in PAGES
        page.register_callbacks!(app)
    end
    return app
end

"""
    main(; host = "127.0.0.1", port = 8050, debug = true)

Build the app and run the server (blocking).
"""
function main(; host = get(ENV, "HOST", "127.0.0.1"),
                port = parse(Int, get(ENV, "PORT", "8050")),
                debug = get(ENV, "DASH_DEBUG", "true") == "true")
    app = make_app(pages = get(ENV, "DASHAPP_PAGES", "false") == "true")
    @info "DashApp listening" url = "http://$host:$port" debug
    run_server(app, host, port; debug = debug)
end

end # module DashApp
