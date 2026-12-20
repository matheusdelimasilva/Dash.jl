# The persistent app shell: navbar, sidebar, router outlet and global stores.

const NAV_GROUPS = ["General", "Plotly", "Dash", "Bootstrap"]

const THEME_OPTIONS = [
    (label = titlecase(lowercase(String(k))), value = String(v))
    for (k, v) in pairs(dbc_themes) if k != :GRID
]

function navbar()
    return dbc_navbar(color = "dark", dark = true, sticky = "top", className = "px-3 shadow-sm") do
        dbc_navbartoggler(id = "sidebar-toggle", className = "me-2 d-lg-none", n_clicks = 0),
        dbc_navbarbrand(
            [html_i(className = "bi bi-speedometer2 me-2"), "DashApp"],
            href = "/", id = "brand-link",
        ),
        dbc_badge("Dash.jl test bench", color = "info", className = "ms-1 d-none d-md-inline"),
        html_div(className = "ms-auto d-flex align-items-center gap-2") do
            html_label("Theme", htmlFor = "theme-select", className = "text-light small mb-0 d-none d-sm-block"),
            dbc_select(
                id = "theme-select",
                options = THEME_OPTIONS,
                value = String(dbc_themes.BOOTSTRAP),
                size = "sm",
                style = Dict("width" => "10rem"),
                persistence = true,
                persistence_type = "local",
            )
        end
    end
end

function sidebar()
    blocks = Any[]
    for group in NAV_GROUPS
        pages = filter(p -> p.in_nav && p.group == group, PAGES)
        isempty(pages) && continue
        push!(blocks, html_div(group, className = "sidebar-heading text-uppercase small text-muted mt-3 mb-1 px-3"))
        push!(blocks, dbc_nav(
            [dbc_navlink([html_i(className = "bi $(p.icon) me-2"), p.name],
                         href = p.path, active = "exact", id = "nav-" * nav_id(p.path))
             for p in pages],
            vertical = true, pills = true,
        ))
    end
    return dbc_collapse(
        html_div(blocks, className = "sidebar py-2"),
        id = "sidebar-collapse",
        is_open = true,
        className = "d-lg-block",
    )
end

"Stable DOM id fragment for a path: `/plots/basic` -> `plots-basic`, `/` -> `home`."
nav_id(path) = path == "/" ? "home" : replace(strip(path, '/'), "/" => "-")

"""
    app_shell()

The top-level layout. It is a function (not a component), so Dash.jl evaluates
it on every full page load; `layout-generated-at` shows when that happened.
"""
function app_shell(; pages::Bool = false)
    return html_div(id = "app-root") do
        # Manual router: the shell owns the `dcc_location`. In Pages mode
        # `page_container()` brings its own (`_pages_location`), so the shell must
        # not add a second one.
        pages ? html_div(id = "pages-mode-marker", hidden = true) : dcc_location(id = "url", refresh = false),
        html_link(id = "theme-link", rel = "stylesheet", href = ""),
        dcc_store(id = "doc-title-sink"),
        dcc_store(id = "session-visits", storage_type = "session", data = 0),
        navbar(),
        dbc_container(fluid = true) do
            dbc_row(className = "flex-nowrap") do
                dbc_col(sidebar(), xs = 12, lg = 2, className = "sidebar-col border-end px-0"),
                dbc_col(xs = 12, lg = 10, className = "content-col py-4 px-4") do
                    # The navigation spinner wraps the breadcrumb, not the page.
                    # dcc_loading hides all of its children while *any*
                    # descendant waits on a callback, so wrapping page-content
                    # blanked the whole page on every hoverData callback. Only
                    # the router writes breadcrumb.items, so this spins only
                    # while a page is being routed.
                    dcc_loading(
                        dbc_breadcrumb(id = "breadcrumb", items = [], className = "small"),
                        id = "page-loading", type = "dot",
                    ),
                    pages ? page_container() : html_div(id = "page-content"),
                    html_footer(className = "text-muted small border-top mt-5 pt-3") do
                        html_span("Layout generated at "),
                        html_code(string(now()), id = "layout-generated-at"),
                        html_span(" · session page views: "),
                        html_span("0", id = "session-visits-display")
                    end
                end
            end
        end
    end
end

"""
    register_shell_callbacks!(app; location = "url", pages = false)

`location` is the id of the `dcc_location` the callbacks listen to: `url` for the
manual router, `_pages_location` in Pages mode. In Pages mode the document title
is set by Pages itself (from each page's `title`), so the title callback is skipped.
"""
function register_shell_callbacks!(app; location::AbstractString = "url", pages::Bool = false)
    # Theme switcher: a persisted dbc_select drives the href of an html_link.
    callback!(app, Output("theme-link", "href"), Input("theme-select", "value")) do theme
        return isnothing(theme) ? String(dbc_themes.BOOTSTRAP) : theme
    end

    # Collapsible sidebar on small screens (navbar toggler -> dbc_collapse).
    callback!(app, Output("sidebar-collapse", "is_open"), Input("sidebar-toggle", "n_clicks"),
              State("sidebar-collapse", "is_open"); prevent_initial_call = true) do n, is_open
        return !is_open
    end

    # Inline clientside callback (JS given as a string) that sets document.title.
    pages || callback!("""
        function(pathname) {
            document.title = 'DashApp · ' + (pathname || '/');
            return pathname;
        }
        """, app, Output("doc-title-sink", "data"), Input(location, "pathname"))

    # Session storage counter: incremented on every navigation, survives reloads.
    callback!(app, Output("session-visits", "data"), Output("session-visits-display", "children"),
              Input(location, "pathname"), State("session-visits", "data")) do _, visits
        n = (isnothing(visits) ? 0 : visits) + 1
        return n, string(n)
    end
    return nothing
end
