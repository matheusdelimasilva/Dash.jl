# /plots/interactive — graph events, crossfiltering, streaming, animation,
# subplots, graph config and loading states.

const PI_CONFIG_OPTIONS = [
    (label = "displayModeBar", value = "displayModeBar"),
    (label = "scrollZoom", value = "scrollZoom"),
    (label = "displaylogo", value = "displaylogo"),
    (label = "editable", value = "editable"),
    (label = "staticPlot", value = "staticPlot"),
    (label = "doubleClick=reset", value = "doubleClick"),
]

function pi_crossfilter_fig()
    df = iris_df()
    codes = Dict("setosa" => "#636efa", "versicolor" => "#ef553b", "virginica" => "#00cc96")
    return Plot(scatter(x = df.sepal_width, y = df.sepal_length, mode = "markers", text = df.species,
                        customdata = collect(1:nrow(df)),
                        marker = attr(color = [codes[s] for s in df.species], size = 9)),
                fig_layout("Box/lasso select, click, hover, zoom"; dragmode = "lasso", clickmode = "event+select",
                           xaxis_title = "Sepal width", yaxis_title = "Sepal length"))
end

function pi_selection_hist(indices)
    df = iris_df()
    sub = isempty(indices) ? df : df[indices, :]
    label = isempty(indices) ? "all $(nrow(df)) points" : "$(length(indices)) selected points"
    return Plot(histogram(x = sub.species, marker_color = "#636efa"),
                fig_layout("Species of $label"; xaxis = attr(categoryorder = "array",
                           categoryarray = ["setosa", "versicolor", "virginica"])))
end

function pi_country_ts_fig(country = "Brazil")
    df = filter(:country => ==(country), gapminder_df())
    return Plot(scatter(x = df.year, y = df.lifeExp, mode = "lines+markers", name = country),
                fig_layout("Life expectancy over time: $country"; yaxis_range = [30, 90]))
end

function pi_gapminder_scatter()
    df = filter(:year => ==(2007), gapminder_df())
    return Plot(scatter(x = df.gdpPercap, y = df.lifeExp, mode = "markers", text = df.country,
                        hovertemplate = "%{text}<extra></extra>", marker = attr(size = 12)),
                fig_layout("Hover a country"; xaxis_type = "log", hovermode = "closest"))
end

function pi_live_fig()
    return Plot(scatter(x = Float64[], y = Float64[], mode = "lines", name = "signal"),
                fig_layout("Streaming via extendData (max 200 points)"; xaxis_title = "tick"))
end

function pi_animation_fig()
    df = gapminder_df()
    years = sort(unique(df.year))
    continents = sort(unique(df.continent))
    function traces_for(y)
        d = filter(:year => ==(y), df)
        return [scatter(x = g.gdpPercap, y = g.lifeExp, mode = "markers", text = g.country, name = c,
                        marker = attr(size = sqrt.(g.pop) ./ 800, sizemin = 4))
                for c in continents for g in [filter(:continent => ==(c), d)]]
    end
    frames = [frame(data = traces_for(y), name = string(y)) for y in years]
    layout = fig_layout("Animation with frames, play/pause and slider";
        xaxis = attr(type = "log", range = [2, 5.5], title = "GDP per capita"),
        yaxis = attr(range = [30, 90], title = "Life expectancy"),
        updatemenus = [attr(
            type = "buttons", showactive = false, x = 0.05, y = -0.15, xanchor = "right", yanchor = "top",
            direction = "left",
            buttons = [
                attr(label = "▶", method = "animate",
                     args = [nothing, attr(frame = attr(duration = 500, redraw = false), fromcurrent = true,
                                           transition = attr(duration = 300))]),
                attr(label = "❚❚", method = "animate",
                     args = [[nothing], attr(frame = attr(duration = 0, redraw = false), mode = "immediate")]),
            ])],
        sliders = [attr(
            active = 0, x = 0.1, len = 0.9, y = -0.1, currentvalue = attr(prefix = "Year: "),
            steps = [attr(label = string(y), method = "animate",
                          args = [[string(y)], attr(mode = "immediate", frame = attr(duration = 300, redraw = false))])
                     for y in years])])
    return Plot(traces_for(first(years)), layout, frames)
end

function pi_subplots_fig()
    p = Plot(Layout(Subplots(rows = 2, cols = 2,
        specs = [Spec(kind = "xy") Spec(kind = "polar"); Spec(kind = "domain") Spec(kind = "xy", secondary_y = true)],
        # PlotlyBase reads the title matrix column-major but lays subplots out
        # row-major, so pass it transposed to get titles over the right cells.
        subplot_titles = permutedims(["xy" "polar"; "domain (pie)" "xy + secondary y"]))))
    add_trace!(p, bar(x = ["a", "b", "c"], y = [3, 1, 2], name = "bar"), row = 1, col = 1)
    add_trace!(p, scatterpolar(r = [1, 2, 3, 2, 1], theta = [0, 72, 144, 216, 288], fill = "toself", name = "polar"),
               row = 1, col = 2)
    add_trace!(p, pie(labels = ["x", "y", "z"], values = [2, 3, 5], name = "pie"), row = 2, col = 1)
    add_trace!(p, scatter(x = 1:5, y = [1, 3, 2, 4, 3], name = "primary"), row = 2, col = 2)
    add_trace!(p, scatter(x = 1:5, y = [100, 80, 120, 90, 110], name = "secondary"), row = 2, col = 2,
               secondary_y = true)
    relayout!(p, title_text = "Subplots API: mixed specs and secondary_y", showlegend = false,
              margin = attr(l = 40, r = 40, t = 70, b = 30))
    return p
end

function pi_cat_subplots_fig()
    x = collect(1:20)
    p1 = Plot(scatter(x = x, y = sin.(x ./ 3), name = "sin"))
    p2 = Plot(bar(x = x, y = cos.(x ./ 3), name = "cos"))
    p3 = Plot(scatter(x = x, y = x .^ 0.5, name = "sqrt", fill = "tozeroy"))
    p4 = Plot(histogram(x = sin.(x), name = "hist"))
    p = [p1 p2; p3 p4]
    relayout!(p, title_text = "Concatenation syntax: [p1 p2; p3 p4]", margin = attr(l = 40, r = 20, t = 50, b = 30))
    return p
end

function pi_animated_bars_fig(seed = 0)
    r = rng(100 + seed)
    return Plot(bar(x = ["A", "B", "C", "D", "E"], y = rand(r, 5) .* 10, marker_color = "#00cc96"),
                fig_layout("dcc_graph animate=true (click randomize)"; yaxis_range = [0, 10]))
end

function plots_interactive_layout(query)
    return html_div() do
        page_header("Interactive graphs",
            "Graph event properties, crossfiltering, extendData streaming, frames, subplots, config and loading.";
            icon = "bi-cursor"),
        section("Crossfilter and graph events",
                features = ["selectedData", "clickData", "hoverData", "relayoutData", "customdata"]) do
            dbc_row() do
                dbc_col(dcc_graph(id = "pi-crossfilter", figure = pi_crossfilter_fig(),
                                  style = Dict("height" => "380px")), md = 7),
                dbc_col(dcc_graph(id = "pi-selection-hist", figure = pi_selection_hist(Int[]),
                                  style = Dict("height" => "380px")), md = 5)
            end,
            dbc_row(className = "g-2") do
                [dbc_col([html_h6(label), output_pre(id)], md = 3) for (label, id) in [
                    ("clickData", "pi-click-out"), ("hoverData", "pi-hover-out"),
                    ("selectedData (points)", "pi-selected-out"), ("relayoutData", "pi-relayout-out")]]
            end
        end,
        grid2(
            section("Hover-driven detail", features = ["hoverData", "clear_on_unhover"]) do
                dcc_graph(id = "pi-hover-source", figure = pi_gapminder_scatter(), clear_on_unhover = false,
                          style = Dict("height" => "300px")),
                dcc_graph(id = "pi-hover-detail", figure = pi_country_ts_fig(), style = Dict("height" => "260px"))
            end,
            section("Live streaming", features = ["extendData", "dcc_interval", "disabled toggle"]) do
                dbc_buttongroup(className = "mb-2") do
                    dbc_button("Start", id = "pi-live-start", color = "success", size = "sm", n_clicks = 0),
                    dbc_button("Stop", id = "pi-live-stop", color = "danger", size = "sm", n_clicks = 0)
                end,
                html_span(" interval disabled: ", className = "small text-muted"),
                html_code("true", id = "pi-live-state"),
                dcc_interval(id = "pi-live-interval", interval = 250, disabled = true, n_intervals = 0),
                dcc_graph(id = "pi-live", figure = pi_live_fig(), style = Dict("height" => "380px"))
            end,
            graph_card("pi-animation", pi_animation_fig(); title = "Animation",
                       features = ["frames", "updatemenus", "sliders"], height = 460),
            graph_card("pi-subplots", pi_subplots_fig(); title = "Subplots (Subplots/Spec API)",
                       features = ["Subplots", "Spec", "add_trace!", "secondary_y"], height = 460),
            graph_card("pi-catplots", pi_cat_subplots_fig(); title = "Subplots ([p1 p2; p3 p4])",
                       features = ["hcat", "vcat", "hvcat"], height = 420),
            section("Graph config", features = ["config", "toImageButtonOptions", "modeBarButtonsToAdd"]) do
                dcc_checklist(id = "pi-config-options", options = PI_CONFIG_OPTIONS, inline = true,
                              value = ["displayModeBar"], inputStyle = Dict("marginRight" => "4px"),
                              labelStyle = Dict("marginRight" => "12px")),
                dcc_graph(id = "pi-config-graph", figure = pi_country_ts_fig("Japan"), style = Dict("height" => "320px"),
                          config = Dict("displayModeBar" => true))
            end,
            section("Animated transitions", features = ["animate", "animation_options"]) do
                dbc_button("Randomize", id = "pi-animate-btn", n_clicks = 0, size = "sm", className = "mb-2"),
                dcc_graph(id = "pi-animate-graph", figure = pi_animated_bars_fig(), animate = true,
                          animation_options = Dict("frame" => Dict("redraw" => false),
                                                   "transition" => Dict("duration" => 500, "easing" => "cubic-in-out")),
                          style = Dict("height" => "320px"))
            end,
            section("Slow callback with dcc_loading", features = ["dcc_loading", "type", "sleep"]) do
                dbc_inputgroup(size = "sm", className = "mb-2") do
                    dbc_inputgrouptext("Loader type"),
                    dbc_select(id = "pi-loading-type", value = "graph",
                               options = [(label = t, value = t) for t in ["graph", "cube", "circle", "dot", "default"]]),
                    dbc_button("Run slow callback (1.5 s)", id = "pi-slow-btn", n_clicks = 0)
                end,
                html_div(id = "pi-loading-wrapper") do
                    dcc_loading(id = "pi-loading", type = "graph",
                        children = dcc_graph(id = "pi-slow-graph", figure = pi_animated_bars_fig(1),
                                             style = Dict("height" => "300px")))
                end
            end,
            section("Clientside figure update", features = ["ClientsideFunction", "State(figure)", "assets JS"]) do
                dbc_input(id = "pi-cs-title", value = "Edited in the browser", debounce = true, className = "mb-2"),
                dcc_graph(id = "pi-cs-graph", figure = pi_country_ts_fig("Kenya"), style = Dict("height" => "300px"))
            end,
        )
    end
end

function plots_interactive_callbacks!(app)
    show(x) = pretty(x)

    callback!(app,
        Output("pi-click-out", "children"), Output("pi-hover-out", "children"),
        Output("pi-selected-out", "children"), Output("pi-relayout-out", "children"),
        Input("pi-crossfilter", "clickData"), Input("pi-crossfilter", "hoverData"),
        Input("pi-crossfilter", "selectedData"), Input("pi-crossfilter", "relayoutData"),
    ) do click, hover, selected, relayout
        npoints = isnothing(selected) ? nothing : (points = length(get(selected, :points, [])),
                                                    range = get(selected, :range, nothing),
                                                    lasso = haskey(selected, :lassoPoints))
        return show(click), show(hover), show(npoints), show(relayout)
    end

    callback!(app, Output("pi-selection-hist", "figure"), Input("pi-crossfilter", "selectedData");
              prevent_initial_call = true) do selected
        isnothing(selected) && return pi_selection_hist(Int[])
        indices = [Int(p[:customdata]) for p in get(selected, :points, []) if haskey(p, :customdata)]
        return pi_selection_hist(indices)
    end

    callback!(app, Output("pi-hover-detail", "figure"), Input("pi-hover-source", "hoverData");
              prevent_initial_call = true) do hover
        isnothing(hover) && throw(PreventUpdate())
        return pi_country_ts_fig(String(hover[:points][1][:text]))
    end

    callback!(app, Output("pi-live-interval", "disabled"), Output("pi-live-state", "children"),
              Input("pi-live-start", "n_clicks"), Input("pi-live-stop", "n_clicks");
              prevent_initial_call = true) do _, _
        trig = callback_context().triggered[1].prop_id
        disabled = trig != "pi-live-start.n_clicks"
        return disabled, string(disabled)
    end

    callback!(app, Output("pi-live", "extendData"), Input("pi-live-interval", "n_intervals");
              prevent_initial_call = true) do n
        y = sin(n / 8) + 0.3 * sin(n / 2.3)
        # [update dict, trace indices, max points]
        return (Dict("x" => [[n]], "y" => [[y]]), [0], 200)
    end

    callback!(app, Output("pi-config-graph", "config"), Input("pi-config-options", "value")) do opts
        opts = something(opts, String[])
        return Dict(
            "displayModeBar" => "displayModeBar" in opts,
            "scrollZoom" => "scrollZoom" in opts,
            "displaylogo" => "displaylogo" in opts,
            "editable" => "editable" in opts,
            "staticPlot" => "staticPlot" in opts,
            "doubleClick" => "doubleClick" in opts ? "reset" : "reset+autosize",
            "toImageButtonOptions" => Dict("format" => "svg", "filename" => "dashapp_export",
                                           "height" => 500, "width" => 800, "scale" => 1),
            "modeBarButtonsToAdd" => ["drawline", "drawopenpath", "drawrect", "eraseshape"],
        )
    end

    callback!(app, Output("pi-animate-graph", "figure"), Input("pi-animate-btn", "n_clicks");
              prevent_initial_call = true) do n
        return pi_animated_bars_fig(n)
    end

    callback!(app, Output("pi-loading", "type"), Input("pi-loading-type", "value")) do t
        return t
    end

    callback!(app, Output("pi-slow-graph", "figure"), Input("pi-slow-btn", "n_clicks");
              prevent_initial_call = true) do n
        sleep(1.5)
        return pi_animated_bars_fig(n + 1)
    end

    # Clientside function defined in assets/clientside.js (namespace "figures").
    callback!(ClientsideFunction("figures", "set_title"), app,
              Output("pi-cs-graph", "figure"), Input("pi-cs-title", "value"), State("pi-cs-graph", "figure");
              prevent_initial_call = true)
    return nothing
end

register_page!(Page(
    path = "/plots/interactive", name = "Interactive graphs", icon = "bi-cursor", group = "Plotly",
    description = "Graph events, crossfilter, extendData streaming, animation frames, subplots, config, loading.",
    layout = plots_interactive_layout, register_callbacks! = plots_interactive_callbacks!,
))
