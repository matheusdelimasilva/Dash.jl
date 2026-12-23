# New components: data grid, dropdown, chart clicks, loading indicator.

const PARTS = let rng = Xoshiro(3),
    kinds = ["Bearing", "Shaft", "Housing", "Seal", "Bracket", "Coupling", "Spring", "Gear"],
    materials = ["Steel", "Aluminium", "Brass", "Nylon"]

    [(part = "$(rand(rng, kinds)) $(1000 + i)", material = rand(rng, materials), stock = rand(rng, 0:240),
      price = round(2 + 90rand(rng)^2; digits = 2)) for i in 1:500]
end
const MATERIALS = [("Steel", "#7d8a92"), ("Aluminium", "#b9c4ca"), ("Brass", "#c9a13b"), ("Copper", "#b8643a"), ("Nylon", "#e9e4d4")]

points_figure(xs, ys) = begin
    n = length(xs)
    slope = n > 1 ? sum((xs .- sum(xs) / n) .* (ys .- sum(ys) / n)) / sum(abs2, xs .- sum(xs) / n) : 0.0
    offset = n > 0 ? sum(ys) / n - slope * sum(xs) / n : 0.0
    line = isfinite(slope) && n > 1 ? [offset, offset + 10slope] : Float64[]
    (
        data = [
            (type = "scatter", mode = "lines", x = [0, 10], y = line, line = (color = PURPLE, width = 3), hoverinfo = "skip"),
            (type = "scatter", mode = "markers", x = xs, y = ys, marker = (color = GREEN, size = 11), hovertemplate = "%{x:.1f}, %{y:.1f}<extra></extra>"),
        ],
        layout = chart_layout(xtitle = "x", ytitle = "y", clickanywhere = true, dragmode = false,
                              xaxis = (range = [0, 10], fixedrange = true), yaxis = (range = [0, 10], fixedrange = true)),
    )
end

components_layout(; _...) = page(
    "Use new components",
    "The component library moved forward by three years, and there is a new package for serious tables.",
    feature(
        "A real data grid",
        "500 parts. Sort, filter under a column title, drag columns around, and double-click a stock or price to edit it. The total follows.",
        html_p(id = "grid-total", className = "figure", role = "status"),
        dag_aggrid(id = "grid", className = "ag-theme-quartz", rowData = PARTS, columnSize = "responsiveSizeToFit",
                   style = (height = "430px", width = "100%"),
                   # [grid-columns]
                   columnDefs = [
                       (field = "part", headerName = "Part", minWidth = 130),
                       (field = "material", headerName = "Material", minWidth = 120),
                       (field = "stock", headerName = "In stock", editable = true, filter = "agNumberColumnFilter", minWidth = 110,
                        cellClassRules = Dict("low-stock" => "params.value < 25")),
                       (field = "price", headerName = "Unit price", editable = true, filter = "agNumberColumnFilter", minWidth = 110,
                        valueFormatter = Dict("function" => "d3.format('.2f')(params.value)")),
                       (headerName = "Value", filter = false, minWidth = 110, valueGetter = Dict("function" => "params.data.stock * params.data.price"),
                        valueFormatter = Dict("function" => "d3.format(',.0f')(params.value)")),
                   ],
                   defaultColDef = (sortable = true, resizable = true, filter = true, floatingFilter = true),
                   # [/grid-columns]
                   );
        then = "`dash_datatable`, which still works but is no longer developed.",
        now = "AG Grid, one of the most widely used web grids, in the companion package `DashAgGrid`.",
        how = how("grid",
            "Install the companion package, then use `dag_aggrid` like any other component. Rows are a list of named tuples.",
            code_text("using Pkg\nPkg.add(url = \"https://github.com/matheusdelimasilva/DashAgGrid.jl\")"; id = "grid-install"),
            code("grid-columns"; title = "The columns of this grid"),
            "Your callbacks can listen to what people do in it. `virtualRowData` holds the rows left after filtering, with edits:",
            code("grid-callback"),
            "**Good to know**\n\n" *
            "- Always give the grid a height, or it will not be visible.\n" *
            "- Formatting expressions such as `valueFormatter` are small pieces of JavaScript that run in the browser."),
    ),
    feature(
        "Click anywhere in a chart",
        "Click on an empty spot to add a point. Julia fits a line through all of them.",
        dcc_graph(id = "points", figure = points_figure([1.5, 4.0, 7.5], [2.0, 4.5, 6.0]), config = PLAIN_CHART, style = (height = "340px",)),
        button("Remove all points", "points-clear"; kind = "quiet");
        then = "Clicks were reported only when they hit an existing data point.",
        now = "Clicks and hovering can be reported from any position in the plot, thanks to Plotly.js 4.",
        how = how("clicks",
            "Set `clickanywhere = true` in the figure's layout. `clickData` then carries `xvals` and `yvals`, the position in the units of your axes. " *
            "`hoveranywhere` does the same for `hoverData`.",
            code("click-anywhere")),
    ),
    feature(
        "Dropdowns with more than text",
        "Options can contain any component, and the list can stay open while you pick several. Type to search.",
        html_div(className = "narrow", dcc_dropdown(
            # [dropdown]
            id = "materials", multi = true, closeOnSelect = false, value = ["Brass", "Copper"],
            options = [(value = name, search = name,
                        label = html_span([html_span(className = "swatch", style = (background = colour,)), name]))
                       for (name, colour) in MATERIALS],
            # [/dropdown]
        ));
        then = "The list closed after every choice.",
        now = "`closeOnSelect = false` keeps it open, and `search` tells the search box what to match.",
        how = how("dropdown", "These are the settings of the dropdown above:", code("dropdown")),
    ),
    feature(
        "Loading indicators that know when to stay quiet",
        "A spinner that flashes for a moment is worse than none. This one appears only when the wait is noticeable.",
        html_div(className = "controls", [button("Quick answer (0.1 s)", "load-quick"; kind = "quiet"), button("Slow answer (2 s)", "load-slow"; kind = "quiet")]),
        # [loading]
        dcc_loading(html_p("Press a button.", id = "load-result", className = "figure"); delay_show = 400, color = GREEN),
        # [/loading]
        ;
        then = "The spinner appeared for every callback, however short.",
        now = "`delay_show` waits before showing it. `delay_hide` keeps it from vanishing too fast.",
        how = how("loading", "Wrap the component, and set the delay in milliseconds:", code("loading"),
                  "To react to some outputs only, list them: `target_components = Dict(\"load-result\" => \"children\")`. " *
                  "`custom_spinner` accepts any component."),
    ),
    html_section(className = "feature", [
        html_h2("Also new"),
        html_ul([
            html_li([html_b("Sliders "), "can format their tooltip (", html_code("tooltip = (template = \"{value} mm\",)"), ") and accept typed values."]),
            html_li([html_b("Upload "), "accepts whole folders with ", html_code("enable_folder_selection = true"), "."]),
            html_li([html_b("Maps "), "no longer need a Mapbox account. Use ", html_code("scattermap"), ", ", html_code("densitymap"), " and ", html_code("choroplethmap"), "."]),
            html_li([html_code("remount(component)"), " resets a component to a fresh state, for example a form after saving."]),
        ]),
    ]),
)

function components_callbacks!(app)
    # [grid-callback]
    callback!(app, Output("grid-total", "children"), Input("grid", "virtualRowData")) do rows
        isnothing(rows) && return "Loading the parts…"
        total = sum((r.stock * r.price for r in rows); init = 0.0)
        return "$(length(rows)) parts worth $(commas(total)) in stock"
    end
    # [/grid-callback]

    # [click-anywhere]
    callback!(app, Output("points", "figure"), Input("points", "clickData"), State("points", "figure");
              prevent_initial_call = true) do click, figure
        isnothing(click) && return no_update()
        points = figure.data[2]
        return points_figure([points.x; click.xvals[1]], [points.y; click.yvals[1]])
    end
    # [/click-anywhere]

    callback!(app, Output("points", "figure"; allow_duplicate = true), Input("points-clear", "n_clicks"); prevent_initial_call = true) do _
        points_figure(Float64[], Float64[])
    end

    callback!(app, Output("load-result", "children"), Input("load-quick", "n_clicks"), Input("load-slow", "n_clicks");
              prevent_initial_call = true) do _, _
        seconds = callback_context().triggered_id == "load-slow" ? 2.0 : 0.1
        sleep(seconds)
        return "Answered after $seconds seconds."
    end
end
