# /plots/maps — geographic traces. The geo traces need no tile server; the
# tile-map traces (open-street-map style) need internet access in the browser.

const PM_PROJECTIONS = ["natural earth", "equirectangular", "orthographic", "mercator", "robinson",
                        "mollweide", "azimuthal equal area", "conic equal area", "kavrayskiy7", "winkel tripel"]

function pm_scattergeo_fig(projection = "natural earth")
    df = CITIES
    return Plot([
        scattergeo(lat = df.lat, lon = df.lon, text = df.city, mode = "markers+text", textposition = "top center",
                   marker = attr(size = df.pop_m ./ 1.5, color = df.pop_m, colorscale = "Reds", showscale = true,
                                 colorbar_title = "Pop (M)", line_width = 0.5), name = "cities"),
        scattergeo(lat = [df.lat[1], df.lat[3], df.lat[4]], lon = [df.lon[1], df.lon[3], df.lon[4]],
                   mode = "lines", line = attr(width = 2, color = "royalblue"), name = "route"),
    ], fig_layout("scattergeo, projection = $projection";
        geo = attr(projection_type = projection, showland = true, landcolor = "rgb(230,230,230)",
                   showocean = true, oceancolor = "rgb(210,230,250)", showcountries = true,
                   countrycolor = "white"),
        showlegend = false))
end

function pm_choropleth_fig(year = 2007, metric = "lifeExp")
    df = filter(:year => ==(year), gapminder_df())
    return Plot(choropleth(locations = df.iso_alpha, z = df[!, metric], text = df.country,
                           colorscale = "Viridis", colorbar_title = metric, marker_line_color = "white"),
                fig_layout("World choropleth: $metric in $year (ISO-3)";
                    geo = attr(showframe = false, projection_type = "natural earth")))
end

function pm_usa_fig()
    df = us_states_df()
    return Plot(choropleth(locations = df.state, z = df.value, locationmode = "USA-states",
                           colorscale = "Blues", colorbar_title = "value"),
                fig_layout("USA states choropleth (locationmode = USA-states)"; geo_scope = "usa"))
end

function pm_tile_fig()
    df = CITIES
    return Plot(scattermapbox(lat = df.lat, lon = df.lon, text = df.city, mode = "markers",
                              marker = attr(size = 12, color = df.pop_m, colorscale = "Plasma")),
                fig_layout("scattermapbox (open-street-map style, needs internet)";
                    mapbox = attr(style = "open-street-map", zoom = 0.6, center = attr(lat = 20, lon = 0))))
end

"MapLibre `scattermap` trace: plotly.js >= 2.35 only (the bundled 2.23 shows empty axes)."
function pm_maplibre_fig()
    df = CITIES
    trace = GenericTrace("scattermap"; lat = df.lat, lon = df.lon, text = df.city, mode = "markers",
                         marker = attr(size = 12, color = df.pop_m, colorscale = "Plasma"))
    return Plot(trace, fig_layout("scattermap (MapLibre, plotly.js >= 2.35)";
        map = attr(style = "open-street-map", zoom = 0.6, center = attr(lat = 20, lon = 0))))
end

function pm_density_fig()
    r = rng(30)
    lat = vcat([c .+ 3randn(r, 40) for c in CITIES.lat]...)
    lon = vcat([c .+ 3randn(r, 40) for c in CITIES.lon]...)
    return Plot(densitymapbox(lat = lat, lon = lon, radius = 12, colorscale = "Hot"),
                fig_layout("densitymapbox (needs internet)";
                    mapbox = attr(style = "carto-positron", zoom = 0.6, center = attr(lat = 20, lon = 0))))
end

function plots_maps_layout(query)
    years = sort(unique(gapminder_df().year))
    return html_div() do
        page_header("Maps", "Geo traces (offline) and tile-map traces (need internet).";
                    icon = "bi-globe-americas"),
        grid2(
            section("Scatter geo", features = ["scattergeo", "geo.projection", "dcc_dropdown"]) do
                dcc_dropdown(id = "pm-projection", options = PM_PROJECTIONS, value = "natural earth", clearable = false),
                dcc_graph(id = "pm-scattergeo", figure = pm_scattergeo_fig(), style = Dict("height" => "420px"))
            end,
            section("Choropleth", features = ["choropleth", "dcc_slider marks", "dcc_radioitems"]) do
                dcc_radioitems(id = "pm-metric", value = "lifeExp", inline = true,
                    options = [(label = " Life expectancy", value = "lifeExp"),
                               (label = " GDP per capita", value = "gdpPercap"),
                               (label = " Population", value = "pop")],
                    labelStyle = Dict("marginRight" => "1rem")),
                dcc_slider(id = "pm-year", min = first(years), max = last(years), step = nothing, value = last(years),
                           marks = Dict(string(y) => string(y) for y in years)),
                dcc_graph(id = "pm-choropleth", figure = pm_choropleth_fig(), style = Dict("height" => "380px"))
            end,
            graph_card("pm-usa", pm_usa_fig(); title = "USA states", features = ["locationmode=USA-states", "geo.scope"],
                       height = 420),
            graph_card("pm-tile", pm_tile_fig(); title = "Tile map", features = ["scattermapbox", "open-street-map"],
                       height = 420,
                       description = "mapbox traces are deprecated in plotly.js 3 and gone in 4 (see the MapLibre card); kept on purpose."),
            graph_card("pm-maplibre", pm_maplibre_fig(); title = "Tile map (MapLibre)",
                       features = ["scattermap", "GenericTrace", "layout.map"], height = 420,
                       description = "Replacement for scattermapbox. Renders only when plotly.js >= 2.35 is loaded " *
                                     "(e.g. DASHAPP_PLOTLYJS=vendor); the bundled 2.23 shows empty axes."),
            graph_card("pm-density", pm_density_fig(); title = "Density map", features = ["densitymapbox", "carto-positron"],
                       height = 420),
        )
    end
end

function plots_maps_callbacks!(app)
    callback!(app, Output("pm-scattergeo", "figure"), Input("pm-projection", "value");
              prevent_initial_call = true) do projection
        return pm_scattergeo_fig(projection)
    end
    callback!(app, Output("pm-choropleth", "figure"), Input("pm-year", "value"), Input("pm-metric", "value");
              prevent_initial_call = true) do year, metric
        return pm_choropleth_fig(year, metric)
    end
    return nothing
end

register_page!(Page(
    path = "/plots/maps", name = "Maps", icon = "bi-globe-americas", group = "Plotly",
    description = "scattergeo with projections, world and USA choropleths, mapbox tile maps.",
    layout = plots_maps_layout, register_callbacks! = plots_maps_callbacks!,
))
