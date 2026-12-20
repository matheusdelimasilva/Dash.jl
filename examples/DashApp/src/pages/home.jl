# /  — index of the pages, build information and routing smoke tests.

pkg_version(m::Module) = something(pkgversion(m), v"0.0.0")

function home_layout(query)
    page_cards = [
        dbc_card(className = "h-100 shadow-sm page-card") do
            dbc_cardbody() do
                html_h5([html_i(className = "bi $(p.icon) me-2"), p.name], className = "card-title"),
                html_p(p.description, className = "card-text small text-muted"),
                dcc_link("Open $(p.path)", href = p.path, className = "stretched-link small",
                         id = "home-link-" * nav_id(p.path))
            end
        end
        for p in PAGES if p.in_nav && p.path != "/"
    ]

    versions = [
        ("Julia", string(VERSION)),
        ("Dash.jl", string(pkg_version(Dash))),
        ("DashBootstrapComponents.jl", string(pkg_version(DashBootstrapComponents))),
        ("PlotlyJS.jl", string(pkg_version(PlotlyJS))),
        ("PlotlyBase.jl", string(pkg_version(PlotlyJS.PlotlyBase))),
        ("Plots.jl", string(pkg_version(Plots))),
        ("DataFrames.jl", string(pkg_version(DataFrames))),
        ("plotly.js override", get(ENV, "DASHAPP_PLOTLYJS", "(none: bundled with dcc)")),
    ]

    greeting = get(query, "greeting", nothing)

    return html_div() do
        page_header("Dash.jl compatibility test bench",
            "A multi-page app that exercises Dash.jl, Dash core/html/table components, " *
            "Dash Bootstrap Components and PlotlyJS.jl. Every page is reachable by URL.";
            icon = "bi-house"),
        isnothing(greeting) ? nothing :
            dbc_alert(["Query string parsed: greeting = ", html_strong(greeting)],
                      id = "home-greeting", color = "success", dismissable = true),
        dbc_row(className = "g-3 mb-4") do
            [dbc_col(c, xs = 12, md = 6, xl = 4) for c in page_cards]
        end,
        grid2(
            section("Build info", features = ["pkgversion", "dbc_table"]) do
                dbc_table(bordered = false, hover = true, size = "sm", id = "home-versions") do
                    html_tbody(vcat(
                        [html_tr([html_th(k), html_td(html_code(v))]) for (k, v) in versions],
                        [html_tr([html_th("plotly.js (in browser)"),
                                  html_td(html_code("…", id = "home-plotlyjs-version"))])],
                    ))
                end,
                dcc_interval(id = "home-plotly-probe", interval = 500, max_intervals = 20)
            end,
            section("Routing tests",
                description = "These links exercise the router: query strings, trailing slashes and unknown paths.",
                features = ["dcc_location", "dcc_link", "query string", "404"]) do
                html_ul([
                    html_li(dcc_link("/?greeting=hello%20world", href = "/?greeting=hello%20world", id = "home-link-query")),
                    html_li(dcc_link("/plots/basic/ (trailing slash)", href = "/plots/basic/", id = "home-link-trailing")),
                    html_li(dcc_link("/does/not/exist (404)", href = "/does/not/exist", id = "home-link-404")),
                    html_li(html_a("/callbacks via full reload (html_a)", href = "/callbacks", id = "home-link-reload")),
                    html_li(dcc_link("/core?tab=upload (deep link into a tab)", href = "/core?tab=upload", id = "home-link-tab")),
                ])
            end,
        )
    end
end

function home_callbacks!(app)
    # Clientside callback that reads window.Plotly.version once dcc has loaded plotly.js.
    callback!("""
        function(n) {
            if (window.Plotly && window.Plotly.version) { return window.Plotly.version; }
            return n >= 19 ? 'not loaded yet (no graph on this page)' : window.dash_clientside.no_update;
        }
        """, app, Output("home-plotlyjs-version", "children"), Input("home-plotly-probe", "n_intervals"))
    return nothing
end

register_page!(Page(
    path = "/", name = "Home", icon = "bi-house", group = "General",
    description = "Index, build info and routing tests.",
    layout = home_layout, register_callbacks! = home_callbacks!,
))
