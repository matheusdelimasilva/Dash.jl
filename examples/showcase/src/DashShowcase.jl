module DashShowcase

using Dash, DashAgGrid
using Base64: base64encode
using Dates: Dates, now
using LinearAlgebra: I
using Printf: @sprintf
using Random: Xoshiro
import DashBase

const ROOT = dirname(@__DIR__)

include("snippets.jl")
include("ui.jl")
include("components.jl")
for file in ("home", "live", "jobs", "updates", "callbacks", "pages", "components", "custom", "connect", "upgrade")
    include("pages/$file.jl")
end

# Read the snippets while the package compiles, and again whenever one of these files changes.
for dir in ("src", "src/pages", "components"), file in readdir(joinpath(ROOT, dir); join = true)
    isfile(file) || continue
    include_dependency(file)
    load_snippets!(file)
end

const MENU = [
    "Speed" => ["/live", "/jobs", "/updates"],
    "Building" => ["/callbacks", "/pages", "/components", "/custom"],
    "Beyond the page" => ["/connect", "/upgrade"],
]

function shell(app)
    names = Dict(p["path"] => p["name"] for p in values(page_registry(app)))
    item(path) = html_li(dcc_link(names[path], href = path, id = (type = "nav", path = path)))
    return [
        html_aside(className = "side", [
            html_div(dcc_link(["Dash.jl ", html_span("showcase")], href = "/"), className = "brand"),
            html_nav([
                html_ul(item("/"));
                [html_div([html_h2(group), html_ul(item.(paths))]) for (group, paths) in MENU]
            ]),
            dcc_checklist(id = "show-code", options = [(label = "Show all instructions", value = "on")], value = String[],
                          className = "switch", persistence = true),
        ]),
        html_main(page_container()),
    ]
end

function make_app()
    Dash.Hooks.clear!()
    # [status-hook]
    Dash.Hooks.route(status; name = "status")
    # [/status-hook]

    app = dash(
        use_pages = true,
        title = "Dash.jl showcase",
        description = "What you can do with Dash.jl now that you could not do with version 1.5.",
        assets_folder = joinpath(ROOT, "assets"),
        health_endpoint = "health",
        update_title = "",
    )

    register(path, name, title, layout, description; kwargs...) =
        register_page!(app, path; name, title = "$title · Dash.jl showcase", layout, description, kwargs...)

    register("/", "Overview", "What's new", home_layout, "A living simulation, and everything that is new since Dash.jl 1.5.")
    register("/live", "Live results", "Live results", live_layout, "Show results while they are being computed, with streaming callbacks.")
    register("/jobs", "Long jobs", "Long jobs", jobs_layout, "Heavy work in the background, with progress, Cancel and stored answers.")
    register("/updates", "Small updates", "Small updates", updates_layout, "Change one part of a big chart without sending it again.")
    register("/callbacks", "Callbacks", "Callbacks", callbacks_layout, "Shared outputs, error messages and named arguments.")
    register("/components", "New components", "New components", components_layout, "A data grid, clicks anywhere in a chart, richer dropdowns.")
    register("/custom", "Your own components", "Your own components", custom_layout, "Build widgets with Julia only, or with one JavaScript file.")
    register("/connect", "Scripts and AI", "Scripts and AI", connect_layout, "One function that answers the page, a script and an AI assistant.")
    register("/upgrade", "Upgrading", "Upgrading", upgrade_layout, "What keeps working when you move from 1.5, and what to check.")

    # [redirects]
    register_page!(app, "/pages"; name = "Pages and links", title = "Pages and links · Dash.jl showcase",
                   description = "Many pages, addresses that carry values, and link previews.",
                   redirect_from = ["/planets"], layout = pages_layout)
    register_page!(app, "/404"; not_found_404 = true, title = "Not found", layout = not_found_layout)
    # [/redirects]

    # [planet-page]
    register_page!(app, "/pages/planet/<id>";
        title = (; id, _...) -> "$(planet_name(id)) · Dash.jl showcase",
        description = (; id, _...) -> "Size, year and gravity of $(planet_name(id)).",
        layout = planet_layout)
    # [/planet-page]

    app.layout = shell(app)

    for register! in (home_callbacks!, live_callbacks!, jobs_callbacks!, updates_callbacks!, callbacks_callbacks!,
                      pages_callbacks!, components_callbacks!, custom_callbacks!, connect_callbacks!)
        register!(app)
    end
    callback!(ClientsideFunction("showcase", "openAll"), app, Output((type = "how", index = ALL), "open"),
              Input("show-code", "value"), State((type = "how", index = ALL), "id"))
    callback!(ClientsideFunction("showcase", "nav"), app, Output((type = "nav", path = ALL), "className"),
              Input("_pages_location", "pathname"), State((type = "nav", path = ALL), "id"))
    return app
end

include("precompile.jl")

function __init__()
    register_components()
    STARTED[] = time()
end

"Start the showcase. Set HOST, PORT or DASH_DEBUG in the environment to change the defaults."
function main()
    Threads.nthreads() > 1 || @warn "Started with one thread. Use `julia -t auto` so heavy demos do not slow down the rest."
    host, port = get(ENV, "HOST", "127.0.0.1"), parse(Int, get(ENV, "PORT", "8060"))
    @info "Open http://$host:$port"
    run_server(make_app(), host, port; debug = get(ENV, "DASH_DEBUG", "false") == "true")
end

end
