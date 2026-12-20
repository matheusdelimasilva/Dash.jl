# /plots/basic — the everyday chart types, built with the PlotlyJS.jl API.

const PB_TEMPLATES = sort!(collect(String.(keys(PlotlyJS.PlotlyBase.templates))))

function pb_scatter_fig(mode = "markers")
    df = iris_df()
    traces = [
        scatter(
            x = g.sepal_length, y = g.petal_length, mode = mode, name = first(g.species),
            marker = attr(size = 9, opacity = 0.8, line = attr(width = 1, color = "white")),
            customdata = g.petal_width,
            hovertemplate = "sepal %{x}<br>petal %{y}<br>width %{customdata}<extra>%{fullData.name}</extra>",
        )
        for g in groupby(sort(df, :sepal_length), :species)
    ]
    return Plot(traces, fig_layout("Scatter by group (hovertemplate, customdata)";
        xaxis_title = "Sepal length", yaxis_title = "Petal length", legend = attr(orientation = "h", y = -0.2)))
end

function pb_lines_fig()
    x = collect(0:0.25:10)
    traces = [
        scatter(x = x, y = sin.(x), mode = "lines", name = "solid", line = attr(width = 3)),
        scatter(x = x, y = sin.(x) .+ 1, mode = "lines", name = "dash", line = attr(dash = "dash")),
        scatter(x = x, y = sin.(x) .+ 2, mode = "lines", name = "dot", line = attr(dash = "dot")),
        scatter(x = x, y = sin.(x) .+ 3, mode = "lines", name = "spline", line = attr(shape = "spline")),
        scatter(x = x[1:4:end], y = sin.(x[1:4:end]) .+ 4, mode = "lines+markers", name = "hv step",
                line = attr(shape = "hv")),
        scatter(x = x, y = sin.(x) .+ 5, mode = "lines+markers+text", name = "text",
                text = [i % 8 == 0 ? string(round(v; digits = 2)) : "" for (i, v) in enumerate(sin.(x))],
                textposition = "top center"),
    ]
    return Plot(traces, fig_layout("Line styles, shapes and text"; hovermode = "x unified"))
end

function pb_bubble_fig()
    df = filter(:year => ==(2007), gapminder_df())
    traces = [
        scatter(x = g.gdpPercap, y = g.lifeExp, mode = "markers", name = first(g.continent),
                text = g.country,
                marker = attr(size = g.pop, sizemode = "area", sizeref = 2 * maximum(df.pop) / 60^2, sizemin = 4))
        for g in groupby(df, :continent)
    ]
    return Plot(traces, fig_layout("Bubble chart (log x axis, sizemode=area)";
        xaxis = attr(type = "log", title = "GDP per capita"), yaxis_title = "Life expectancy"))
end

function pb_bar_fig(barmode = "group")
    df = sales_df()
    regions = unique(df.region)
    traces = [bar(x = g.product, y = g.units, name = first(g.region)) for g in groupby(df, :region)]
    return Plot(traces, fig_layout("Bar chart, barmode = $(barmode)"; barmode = barmode,
        xaxis_title = "Product", yaxis_title = "Units"))
end

function pb_hbar_fig()
    df = sort(combine(groupby(sales_df(), :product), :revenue => sum => :revenue), :revenue)
    return Plot(bar(y = df.product, x = df.revenue, orientation = "h",
                    text = ["\$" * string(round(Int, v)) for v in df.revenue], textposition = "outside",
                    marker_color = df.revenue, marker_colorscale = "Viridis"),
                fig_layout("Horizontal bar with text and colorscale"; xaxis_range = [0, maximum(df.revenue) * 1.2]))
end

function pb_pie_fig()
    df = combine(groupby(sales_df(), :region), :revenue => sum => :revenue)
    return Plot([
        pie(labels = df.region, values = df.revenue, name = "Pie", domain = attr(x = [0, 0.48]),
            textinfo = "label+percent", pull = [0.08, 0, 0, 0]),
        pie(labels = df.region, values = df.revenue, name = "Donut", hole = 0.5, domain = attr(x = [0.52, 1]),
            sort = false, direction = "clockwise"),
    ], fig_layout("Pie and donut (domain, hole, pull)";
        annotations = [attr(text = "donut", x = 0.76, y = 0.5, showarrow = false, font_size = 16)]))
end

function pb_hist_fig(histnorm = "")
    df = iris_df()
    traces = [histogram(x = g.sepal_length, name = first(g.species), opacity = 0.65, nbinsx = 20, histnorm = histnorm)
              for g in groupby(df, :species)]
    label = isempty(histnorm) ? "count" : histnorm
    return Plot(traces, fig_layout("Overlaid histograms, histnorm = $label"; barmode = "overlay"))
end

function pb_box_violin_fig()
    df = iris_df()
    traces = vcat(
        [box(y = g.petal_length, name = first(g.species), boxpoints = "all", jitter = 0.4, notched = true,
             xaxis = "x", yaxis = "y", legendgroup = "box") for g in groupby(df, :species)],
        [violin(y = g.petal_length, x = g.species, name = first(g.species), box_visible = true,
                meanline_visible = true, xaxis = "x2", yaxis = "y2", showlegend = false) for g in groupby(df, :species)],
    )
    return Plot(traces, fig_layout("Box (notched, all points) and violin";
        xaxis = attr(domain = [0, 0.48]), xaxis2 = attr(domain = [0.52, 1], anchor = "y2"),
        yaxis2 = attr(anchor = "x2", matches = "y"), showlegend = false))
end

function pb_area_fig()
    df = timeseries_df(n = 72)
    return Plot([
        scatter(x = df.time, y = df.temperature, stackgroup = "one", name = "temperature", mode = "none"),
        scatter(x = df.time, y = df.humidity ./ 5, stackgroup = "one", name = "humidity / 5", mode = "none"),
        scatter(x = df.time, y = fill(5.0, nrow(df)), fill = "tozeroy", name = "baseline (tozeroy)",
                line = attr(color = "black", dash = "dot")),
    ], fig_layout("Stacked area (stackgroup) and fill"))
end

function pb_error_fig()
    x = collect(1:10)
    r = rng(10)
    y = 2 .* x .+ randn(r, 10)
    return Plot([
        scatter(x = x, y = y, mode = "markers", name = "symmetric",
                error_y = attr(type = "data", array = fill(1.5, 10), visible = true)),
        scatter(x = x, y = y .+ 8, mode = "markers", name = "asymmetric + x",
                error_y = attr(type = "data", symmetric = false, array = fill(2.0, 10), arrayminus = fill(0.5, 10)),
                error_x = attr(type = "percent", value = 5)),
        bar(x = x, y = y ./ 2, name = "bar with sqrt error", error_y = attr(type = "sqrt"), opacity = 0.5),
    ], fig_layout("Error bars (data, percent, sqrt)"))
end

function pb_timeseries_fig()
    df = stock_df()
    return Plot(scatter(x = df.date, y = df.close, mode = "lines", name = "close"),
        fig_layout("Date axis with range slider and range selector";
            xaxis = attr(
                rangeslider = attr(visible = true),
                rangeselector = attr(buttons = [
                    attr(count = 7, label = "1w", step = "day", stepmode = "backward"),
                    attr(count = 1, label = "1m", step = "month", stepmode = "backward"),
                    attr(count = 3, label = "3m", step = "month", stepmode = "backward"),
                    attr(step = "all"),
                ]),
            )))
end

function pb_dual_axis_fig()
    df = timeseries_df(n = 96)
    return Plot([
        scatter(x = df.time, y = df.temperature, name = "temperature (°C)", yaxis = "y"),
        scatter(x = df.time, y = df.pressure, name = "pressure (hPa)", yaxis = "y2", line_dash = "dot"),
    ], fig_layout("Secondary y axis (overlaying)";
        yaxis = attr(title = "°C"),
        yaxis2 = attr(title = "hPa", overlaying = "y", side = "right", showgrid = false),
        legend = attr(x = 0.01, y = 0.99)))
end

function pb_annotations_fig()
    x = collect(1:20)
    y = @. 3 + sin(x / 3) * 2
    layout = fig_layout("Annotations, shapes, hline/vline";
        shapes = [
            hline(3; line_dash = "dash", line_color = "gray"),
            vline(10; line_color = "red"),
            rect(14, 18, 0, 6; fillcolor = "LightSalmon", opacity = 0.3, line_width = 0, layer = "below"),
            circle(1, 4, 4, 6; line_color = "purple"),
        ],
        annotations = [
            attr(x = 10, y = maximum(y), text = "vline at x=10", showarrow = true, arrowhead = 2, ax = 40, ay = -40),
            attr(x = 16, y = 5.5, text = "<b>shaded</b> region", showarrow = false),
            attr(xref = "paper", yref = "paper", x = 1, y = -0.12, text = "paper-referenced note",
                 showarrow = false, font = attr(size = 10, color = "gray")),
        ])
    return Plot(scatter(x = x, y = y, mode = "lines+markers", name = "signal"), layout)
end

function pb_webgl_fig()
    r = rng(11)
    n = 10_000
    x = round.(randn(r, n); digits = 3)
    y = round.(x .* 0.6 .+ randn(r, n) .* 0.8; digits = 3)
    return Plot(scattergl(x = x, y = y, mode = "markers",
                          marker = attr(size = 3, color = y, colorscale = "Portland", showscale = true)),
                fig_layout("scattergl: 10k points (WebGL)"))
end

function pb_template_fig(template = "plotly")
    df = filter(:continent => ==("Europe"), gapminder_df())
    traces = [scatter(x = g.year, y = g.lifeExp, name = first(g.country), mode = "lines+markers")
              for g in groupby(df, :country)]
    return Plot(traces, fig_layout("Template: $template";
        template = PlotlyJS.PlotlyBase.templates[Symbol(template)]))
end

function pb_axes_fig()
    cats = ["low", "medium", "high", "very high"]
    return Plot([
        bar(x = cats, y = [3, 7, 4, 9], name = "category order", xaxis = "x", yaxis = "y"),
        scatter(x = 1:10, y = 10 .^ (1:10), mode = "lines+markers", name = "log y", xaxis = "x2", yaxis = "y2"),
    ], fig_layout("Axis types: category (custom order) and log";
        xaxis = attr(domain = [0, 0.45], categoryorder = "array", categoryarray = reverse(cats)),
        xaxis2 = attr(domain = [0.55, 1], anchor = "y2"),
        yaxis2 = attr(type = "log", anchor = "x2", exponentformat = "power"),
        showlegend = false))
end

function plots_basic_layout(query)
    return html_div() do
        page_header("Basic charts", "Core trace types and layout features built with PlotlyJS.jl.";
                    icon = "bi-graph-up"),
        grid2(
            section("Scatter / line mode", features = ["scatter", "hovertemplate", "callback"]) do
                dbc_radioitems(id = "pb-scatter-mode", inline = true, value = "markers",
                    options = [(label = m, value = m) for m in ["markers", "lines", "lines+markers"]]),
                dcc_graph(id = "pb-scatter", figure = pb_scatter_fig(), style = Dict("height" => "360px"))
            end,
            graph_card("pb-lines", pb_lines_fig(); title = "Line styles",
                       features = ["line.dash", "line.shape", "hovermode=x unified"]),
            graph_card("pb-bubble", pb_bubble_fig(); title = "Bubble",
                       features = ["marker.size", "sizemode", "log axis"]),
            section("Bars", features = ["bar", "barmode", "dbc_radioitems"]) do
                dbc_radioitems(id = "pb-barmode", inline = true, value = "group",
                    options = [(label = m, value = m) for m in ["group", "stack", "relative", "overlay"]]),
                dcc_graph(id = "pb-bar", figure = pb_bar_fig(), style = Dict("height" => "360px"))
            end,
            graph_card("pb-hbar", pb_hbar_fig(); title = "Horizontal bar",
                       features = ["orientation=h", "text", "marker.colorscale"]),
            graph_card("pb-pie", pb_pie_fig(); title = "Pie & donut", features = ["pie", "hole", "domain"]),
            section("Histograms", features = ["histogram", "histnorm", "dcc_dropdown"]) do
                dcc_dropdown(id = "pb-histnorm", clearable = false, value = "",
                    options = [(label = isempty(v) ? "count" : v, value = v)
                               for v in ["", "percent", "probability", "density", "probability density"]]),
                dcc_graph(id = "pb-hist", figure = pb_hist_fig(), style = Dict("height" => "340px"))
            end,
            graph_card("pb-boxviolin", pb_box_violin_fig(); title = "Box & violin",
                       features = ["box", "violin", "matches axis"]),
            graph_card("pb-area", pb_area_fig(); title = "Area", features = ["stackgroup", "fill=tozeroy"]),
            graph_card("pb-error", pb_error_fig(); title = "Error bars", features = ["error_y", "error_x"]),
            graph_card("pb-timeseries", pb_timeseries_fig(); title = "Time series",
                       features = ["Date axis", "rangeslider", "rangeselector"]),
            graph_card("pb-dual", pb_dual_axis_fig(); title = "Dual axis", features = ["yaxis2", "overlaying"]),
            graph_card("pb-annotations", pb_annotations_fig(); title = "Annotations & shapes",
                       features = ["hline", "vline", "rect", "circle", "annotations"]),
            graph_card("pb-webgl", pb_webgl_fig(); title = "WebGL", features = ["scattergl", "showscale"]),
            section("Templates", features = ["layout.template", "PlotlyBase.templates"]) do
                dcc_dropdown(id = "pb-template", clearable = false, value = "plotly",
                             options = [(label = t, value = t) for t in PB_TEMPLATES]),
                dcc_graph(id = "pb-template-graph", figure = pb_template_fig(), style = Dict("height" => "340px"))
            end,
            graph_card("pb-axes", pb_axes_fig(); title = "Axis types",
                       features = ["categoryorder", "type=log", "exponentformat"]),
        )
    end
end

function plots_basic_callbacks!(app)
    callback!(app, Output("pb-scatter", "figure"), Input("pb-scatter-mode", "value");
              prevent_initial_call = true) do mode
        return pb_scatter_fig(mode)
    end
    callback!(app, Output("pb-bar", "figure"), Input("pb-barmode", "value"); prevent_initial_call = true) do mode
        return pb_bar_fig(mode)
    end
    callback!(app, Output("pb-hist", "figure"), Input("pb-histnorm", "value"); prevent_initial_call = true) do norm
        return pb_hist_fig(something(norm, ""))
    end
    callback!(app, Output("pb-template-graph", "figure"), Input("pb-template", "value");
              prevent_initial_call = true) do template
        return pb_template_fig(template)
    end
    return nothing
end

register_page!(Page(
    path = "/plots/basic", name = "Basic charts", icon = "bi-graph-up", group = "Plotly",
    description = "Scatter, line, bar, pie, histogram, box, violin, area, error bars, time series, shapes, WebGL, templates.",
    layout = plots_basic_layout, register_callbacks! = plots_basic_callbacks!,
))
