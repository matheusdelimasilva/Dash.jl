# /plots/scientific — statistical, 3D, polar, hierarchical, flow and finance traces.

const PS_COLORSCALES = ["Viridis", "Cividis", "Plasma", "Inferno", "Magma", "Jet", "RdBu", "Portland", "Picnic", "Greys"]

function ps_heatmap_fig(colorscale = "Viridis")
    days = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
    hours = ["$(h):00" for h in 0:3:21]
    r = rng(20)
    z = round.(rand(r, length(days), length(hours)) .* 100; digits = 0)
    return Plot(heatmap(z = z, x = hours, y = days, colorscale = colorscale, texttemplate = "%{z}",
                        hovertemplate = "%{y} %{x}: %{z}<extra></extra>"),
                fig_layout("Heatmap with texttemplate ($colorscale)"))
end

function ps_contour_fig(colorscale = "Viridis")
    xs, ys, z = peaks(60)
    return Plot(contour(x = xs, y = ys, z = z, colorscale = colorscale,
                        contours = attr(coloring = "heatmap", showlabels = true, labelfont = attr(color = "white"))),
                fig_layout("Contour (heatmap coloring, labels)"))
end

function ps_hist2d_fig()
    df = iris_df()
    return Plot([
        histogram2dcontour(x = df.sepal_length, y = df.petal_length, colorscale = "Blues", ncontours = 15,
                           showscale = false),
        scatter(x = df.sepal_length, y = df.petal_length, mode = "markers",
                marker = attr(size = 3, color = "rgba(0,0,0,0.5)")),
    ], fig_layout("histogram2dcontour + scatter overlay"; showlegend = false))
end

function ps_surface_fig(freq = 1.0, colorscale = "Viridis")
    xs, ys, z = peaks(40)
    z = z .* cos.(freq .* (xs' .^ 2 .+ ys .^ 2) ./ 4)
    return Plot(surface(x = xs, y = ys, z = z, colorscale = colorscale,
                        contours = attr(z = attr(show = true, usecolormap = true, project_z = true))),
                Layout(title = attr(text = "3D surface (freq = $(freq))"), margin = attr(l = 0, r = 0, t = 40, b = 0),
                       scene = attr(camera = attr(eye = attr(x = 1.6, y = 1.6, z = 0.8)))))
end

function ps_scatter3d_fig()
    t = range(0, 8π; length = 400)
    return Plot([
        scatter3d(x = cos.(t), y = sin.(t), z = t, mode = "lines", line = attr(width = 6, color = t, colorscale = "Viridis"),
                  name = "helix"),
        scatter3d(x = cos.(t[1:20:end]) .* 1.2, y = sin.(t[1:20:end]) .* 1.2, z = t[1:20:end], mode = "markers",
                  marker = attr(size = 4, symbol = "diamond"), name = "markers"),
    ], Layout(title = attr(text = "scatter3d (lines + markers)"), margin = attr(l = 0, r = 0, t = 40, b = 0)))
end

function ps_mesh3d_fig()
    # Tetrahedron
    return Plot(mesh3d(x = [0, 1, 2, 0], y = [0, 0, 1, 2], z = [0, 2, 0, 1],
                       i = [0, 0, 0, 1], j = [1, 2, 3, 2], k = [2, 3, 1, 3],
                       intensity = [0, 0.33, 0.66, 1], colorscale = "Portland", showscale = true, opacity = 0.9),
                Layout(title = attr(text = "mesh3d (intensity)"), margin = attr(l = 0, r = 0, t = 40, b = 0)))
end

function ps_cone_fig()
    xs = repeat([0.0, 1.0, 2.0], inner = 9)
    ys = repeat(repeat([0.0, 1.0, 2.0], inner = 3), 3)
    zs = repeat([0.0, 1.0, 2.0], 9)
    return Plot(cone(x = xs, y = ys, z = zs, u = -ys, v = xs, w = fill(0.5, 27), sizemode = "absolute", sizeref = 0.6,
                     colorscale = "Blues"),
                Layout(title = attr(text = "cone (vector field)"), margin = attr(l = 0, r = 0, t = 40, b = 0)))
end

function ps_polar_fig()
    theta = collect(0:10:350)
    return Plot([
        scatterpolar(r = 1 .+ 0.5 .* sin.(deg2rad.(theta) .* 3), theta = theta, mode = "lines", name = "rose",
                     fill = "toself", subplot = "polar"),
        barpolar(r = [3, 5, 2, 4, 6, 3, 4, 2], theta = 0:45:315, name = "wind", subplot = "polar2",
                 marker_color = 0:45:315, marker_colorscale = "Viridis"),
    ], fig_layout("scatterpolar (fill) and barpolar";
        polar = attr(domain = attr(x = [0, 0.46])),
        polar2 = attr(domain = attr(x = [0.54, 1]), angularaxis = attr(direction = "clockwise", rotation = 90)),
        showlegend = false))
end

function ps_ternary_fig()
    r = rng(21)
    a = rand(r, 30); b = rand(r, 30); c = rand(r, 30)
    s = a .+ b .+ c
    return Plot(scatterternary(a = a ./ s, b = b ./ s, c = c ./ s, mode = "markers",
                               marker = attr(size = 10, color = a ./ s, colorscale = "Viridis", symbol = "circle")),
                fig_layout("scatterternary";
                    ternary = attr(aaxis_title = "A", baxis_title = "B", caxis_title = "C", sum = 1)))
end

function ps_parcoords_fig()
    df = iris_df()
    codes = Dict("setosa" => 0, "versicolor" => 1, "virginica" => 2)
    return Plot(parcoords(
        line = attr(color = [codes[s] for s in df.species], colorscale = "Portland"),
        dimensions = [
            attr(label = "Sepal L", values = df.sepal_length),
            attr(label = "Sepal W", values = df.sepal_width, constraintrange = [3, 3.8]),
            attr(label = "Petal L", values = df.petal_length),
            attr(label = "Petal W", values = df.petal_width),
            attr(label = "Species", values = [codes[s] for s in df.species],
                 tickvals = [0, 1, 2], ticktext = ["setosa", "versicolor", "virginica"]),
        ]), fig_layout("parcoords (constraintrange, ticktext)"))
end

function ps_parcats_fig()
    df = sales_df()
    return Plot(parcats(dimensions = [
            attr(label = "Region", values = df.region),
            attr(label = "Product", values = df.product),
            attr(label = "In stock", values = string.(df.in_stock)),
        ], line = attr(color = df.units, colorscale = "Tealrose", shape = "hspline")),
        fig_layout("parcats"))
end

function ps_sankey_fig()
    return Plot(sankey(
        arrangement = "snap",
        node = attr(label = SANKEY.labels, pad = 15, thickness = 18, line = attr(color = "black", width = 0.5)),
        link = attr(source = SANKEY.source, target = SANKEY.target, value = SANKEY.value),
    ), fig_layout("sankey"))
end

function ps_hierarchy_fig(kind = "treemap")
    common = (ids = HIERARCHY.ids, labels = HIERARCHY.labels, parents = HIERARCHY.parents, values = HIERARCHY.values)
    trace = if kind == "treemap"
        treemap(; common..., textinfo = "label+value", branchvalues = "remainder")
    elseif kind == "sunburst"
        sunburst(; common..., branchvalues = "remainder", insidetextorientation = "radial")
    else
        icicle(; common..., branchvalues = "remainder", tiling = attr(orientation = "v"))
    end
    return Plot(trace, fig_layout("Hierarchy: $kind"))
end

function ps_funnel_waterfall_fig()
    return Plot([
        funnel(y = ["Visits", "Signups", "Trials", "Purchases"], x = [1000, 420, 180, 64],
               textinfo = "value+percent initial", xaxis = "x", yaxis = "y"),
        waterfall(x = ["Start", "Sales", "Refunds", "Costs", "Tax", "End"], y = [100, 60, -15, -40, -10, 0],
                  measure = ["absolute", "relative", "relative", "relative", "relative", "total"],
                  connector = attr(line = attr(color = "gray")), xaxis = "x2", yaxis = "y2"),
    ], fig_layout("funnel and waterfall";
        xaxis = attr(domain = [0, 0.45]), xaxis2 = attr(domain = [0.55, 1], anchor = "y2"),
        yaxis2 = attr(anchor = "x2"), showlegend = false))
end

function ps_funnelarea_fig()
    return Plot(funnelarea(values = [5, 4, 3, 2, 1], text = ["Lead", "Qualified", "Proposal", "Negotiation", "Won"],
                           marker = attr(colors = ["#264653", "#2a9d8f", "#e9c46a", "#f4a261", "#e76f51"])),
                fig_layout("funnelarea"))
end

function ps_finance_fig(kind = "candlestick")
    df = stock_df(n = 60)
    trace = kind == "candlestick" ?
        candlestick(x = df.date, open = df.open, high = df.high, low = df.low, close = df.close, name = "OHLC") :
        ohlc(x = df.date, open = df.open, high = df.high, low = df.low, close = df.close, name = "OHLC")
    return Plot([trace, bar(x = df.date, y = df.volume, name = "volume", yaxis = "y2", opacity = 0.3,
                            marker_color = "gray")],
                fig_layout("$kind with volume";
                    xaxis = attr(rangeslider_visible = false),
                    yaxis = attr(domain = [0.3, 1]), yaxis2 = attr(domain = [0, 0.25]), showlegend = false))
end

function ps_indicator_fig(value = 72)
    return Plot([
        indicator(mode = "gauge+number+delta", value = value, delta = attr(reference = 60),
                  domain = attr(x = [0, 0.5], y = [0, 1]), title = attr(text = "Gauge"),
                  gauge = attr(axis = attr(range = [0, 100]), bar = attr(color = "darkblue"),
                               steps = [attr(range = [0, 50], color = "lightgray"), attr(range = [50, 80], color = "gray")],
                               threshold = attr(line = attr(color = "red", width = 4), value = 90))),
        indicator(mode = "number+delta", value = value * 13.7, number = attr(prefix = "\$", valueformat = ",.0f"),
                  delta = attr(reference = 900, relative = true, valueformat = ".1%"),
                  domain = attr(x = [0.55, 1], y = [0.5, 1]), title = attr(text = "Number + delta")),
        indicator(mode = "gauge+number", value = value / 2, gauge = attr(shape = "bullet", axis_range = [0, 50]),
                  domain = attr(x = [0.6, 1], y = [0.1, 0.3]), title = attr(text = "Bullet")),
    ], Layout(margin = attr(l = 30, r = 30, t = 40, b = 20)))
end

function ps_splom_fig()
    df = iris_df()
    codes = Dict("setosa" => 0, "versicolor" => 1, "virginica" => 2)
    return Plot(splom(dimensions = [attr(label = String(c), values = df[!, c])
                                    for c in [:sepal_length, :sepal_width, :petal_length, :petal_width]],
                      marker = attr(color = [codes[s] for s in df.species], colorscale = "Portland", size = 4),
                      diagonal_visible = false, showupperhalf = false),
                fig_layout("splom (scatter matrix)"))
end

function ps_table_trace_fig()
    df = first(sales_df(), 8)
    return Plot(PlotlyJS.table(
        header = attr(values = ["Region", "Product", "Units", "Revenue"], fill_color = "paleturquoise", align = "left"),
        cells = attr(values = [df.region, df.product, df.units, df.revenue], fill_color = "lavender", align = "left",
                     format = ["", "", "", ",.2f"]),
    ), fig_layout("table trace"))
end

function ps_image_fig()
    n = 32
    img = [[[round(Int, 255 * x / n), round(Int, 255 * y / n), 128] for x in 1:n] for y in 1:n]
    return Plot(PlotlyJS.image(z = img), fig_layout("image trace (RGB z)"))
end

function ps_carpet_fig()
    return Plot([
        carpet(a = [4, 4, 4, 4.5, 4.5, 4.5, 5, 5, 5, 6, 6, 6], b = [1, 2, 3, 1, 2, 3, 1, 2, 3, 1, 2, 3],
               y = [2, 3.5, 4, 3, 4.5, 5, 5.5, 6.5, 7.5, 8, 8.5, 10],
               aaxis = attr(tickprefix = "a = ", smoothing = 0.2), baxis = attr(tickprefix = "b = ", smoothing = 0.4)),
        scattercarpet(a = [4, 4.5, 5, 6], b = [2.5, 2.5, 2.5, 2.5], mode = "lines+markers", name = "b = 2.5"),
    ], fig_layout("carpet + scattercarpet"; showlegend = false))
end

function plots_scientific_layout(query)
    return html_div() do
        page_header("Scientific & specialised charts",
            "Statistical, 3D, polar, ternary, hierarchical, flow, finance and indicator traces.";
            icon = "bi-bar-chart-steps"),
        section("Controls", features = ["dcc_dropdown", "dcc_slider", "multi-output callback"]) do
            dbc_row(className = "g-3") do
                dbc_col(md = 4) do
                    dbc_label("Colorscale (heatmap, contour, surface)", html_for = "ps-colorscale"),
                    dcc_dropdown(id = "ps-colorscale", options = PS_COLORSCALES, value = "Viridis", clearable = false)
                end,
                dbc_col(md = 4) do
                    dbc_label("Surface frequency", html_for = "ps-freq"),
                    dcc_slider(id = "ps-freq", min = 0, max = 4, step = 0.5, value = 1,
                               marks = Dict(string(v) => string(v) for v in 0:4),
                               tooltip = Dict("placement" => "bottom", "always_visible" => false))
                end,
                dbc_col(md = 4) do
                    dbc_label("Gauge value", html_for = "ps-gauge"),
                    dcc_slider(id = "ps-gauge", min = 0, max = 100, step = 1, value = 72,
                               marks = Dict("0" => "0", "50" => "50", "100" => "100"))
                end
            end
        end,
        grid2(
            graph_card("ps-heatmap", ps_heatmap_fig(); title = "Heatmap", features = ["heatmap", "texttemplate"]),
            graph_card("ps-contour", ps_contour_fig(); title = "Contour", features = ["contour", "showlabels"]),
            graph_card("ps-surface", ps_surface_fig(); title = "Surface", features = ["surface", "scene.camera"], height = 450),
            graph_card("ps-scatter3d", ps_scatter3d_fig(); title = "Scatter 3D", features = ["scatter3d"], height = 450),
            graph_card("ps-mesh3d", ps_mesh3d_fig(); title = "Mesh 3D", features = ["mesh3d", "intensity"]),
            graph_card("ps-cone", ps_cone_fig(); title = "Cone", features = ["cone"]),
            graph_card("ps-hist2d", ps_hist2d_fig(); title = "2D histogram contour", features = ["histogram2dcontour"]),
            graph_card("ps-polar", ps_polar_fig(); title = "Polar", features = ["scatterpolar", "barpolar", "polar2"]),
            graph_card("ps-ternary", ps_ternary_fig(); title = "Ternary", features = ["scatterternary"]),
            graph_card("ps-parcoords", ps_parcoords_fig(); title = "Parallel coordinates", features = ["parcoords"]),
            graph_card("ps-parcats", ps_parcats_fig(); title = "Parallel categories", features = ["parcats"]),
            graph_card("ps-sankey", ps_sankey_fig(); title = "Sankey", features = ["sankey"]),
            section("Hierarchy", features = ["treemap", "sunburst", "icicle", "dbc_tabs"]) do
                dbc_tabs(id = "ps-hierarchy-tabs", active_tab = "treemap", children = [
                    dbc_tab(label = "Treemap", tab_id = "treemap"),
                    dbc_tab(label = "Sunburst", tab_id = "sunburst"),
                    dbc_tab(label = "Icicle", tab_id = "icicle"),
                ]),
                dcc_graph(id = "ps-hierarchy", figure = ps_hierarchy_fig(), style = Dict("height" => "360px"))
            end,
            graph_card("ps-funnel", ps_funnel_waterfall_fig(); title = "Funnel & waterfall", features = ["funnel", "waterfall"]),
            graph_card("ps-funnelarea", ps_funnelarea_fig(); title = "Funnel area", features = ["funnelarea"]),
            section("Finance", features = ["candlestick", "ohlc", "dbc_buttongroup"]) do
                dbc_radioitems(id = "ps-finance-kind", className = "btn-group", inputClassName = "btn-check",
                    labelClassName = "btn btn-outline-primary btn-sm", labelCheckedClassName = "active",
                    value = "candlestick",
                    options = [(label = "Candlestick", value = "candlestick"), (label = "OHLC", value = "ohlc")]),
                dcc_graph(id = "ps-finance", figure = ps_finance_fig(), style = Dict("height" => "380px"))
            end,
            graph_card("ps-indicator", ps_indicator_fig(); title = "Indicators", features = ["indicator", "gauge", "bullet"]),
            graph_card("ps-splom", ps_splom_fig(); title = "Scatter matrix", features = ["splom"], height = 450),
            graph_card("ps-table", ps_table_trace_fig(); title = "Table trace", features = ["table (trace)"]),
            graph_card("ps-image", ps_image_fig(); title = "Image trace", features = ["image"]),
            graph_card("ps-carpet", ps_carpet_fig(); title = "Carpet", features = ["carpet", "scattercarpet"]),
        )
    end
end

function plots_scientific_callbacks!(app)
    # One input fanning out to three figures (multi-output, vector syntax).
    callback!(app,
        [Output("ps-heatmap", "figure"), Output("ps-contour", "figure"), Output("ps-surface", "figure")],
        [Input("ps-colorscale", "value"), Input("ps-freq", "value")];
        prevent_initial_call = true,
    ) do colorscale, freq
        ctx = callback_context()
        triggered = [t.prop_id for t in ctx.triggered]
        # Only the surface depends on the frequency slider; skip the other two.
        if triggered == ["ps-freq.value"]
            return no_update(), no_update(), ps_surface_fig(freq, colorscale)
        end
        return ps_heatmap_fig(colorscale), ps_contour_fig(colorscale), ps_surface_fig(freq, colorscale)
    end
    callback!(app, Output("ps-indicator", "figure"), Input("ps-gauge", "value"); prevent_initial_call = true) do v
        return ps_indicator_fig(v)
    end
    callback!(app, Output("ps-hierarchy", "figure"), Input("ps-hierarchy-tabs", "active_tab");
              prevent_initial_call = true) do tab
        return ps_hierarchy_fig(tab)
    end
    callback!(app, Output("ps-finance", "figure"), Input("ps-finance-kind", "value"); prevent_initial_call = true) do kind
        return ps_finance_fig(kind)
    end
    return nothing
end

register_page!(Page(
    path = "/plots/scientific", name = "Scientific charts", icon = "bi-bar-chart-steps", group = "Plotly",
    description = "Heatmap, contour, 3D (surface, scatter3d, mesh3d, cone), polar, ternary, parcoords, sankey, " *
                  "treemap/sunburst/icicle, funnel, waterfall, finance, indicators, splom, table, image, carpet.",
    layout = plots_scientific_layout, register_callbacks! = plots_scientific_callbacks!,
))
