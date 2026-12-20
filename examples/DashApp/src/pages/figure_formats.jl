# /plots/formats — the same figure expressed in every Julia representation that
# Dash.jl accepts for `dcc_graph.figure`. This is the most serialization-heavy
# page and the most likely to catch backwards-compatibility regressions.

const FF_X = [1, 2, 3, 4, 5]
const FF_Y = [2, 6, 3, 8, 5]

"Every figure representation, as `(key, label, constructor)`."
const FIGURE_FORMATS = [
    ("namedtuple", "NamedTuple",
     () -> (data = [(x = FF_X, y = FF_Y, type = "scatter", mode = "lines+markers", name = "NamedTuple")],
            layout = (title = (text = "NamedTuple",), margin = (l = 40, r = 20, t = 40, b = 30)))),
    ("dict_string", "Dict{String,Any}",
     () -> Dict("data" => [Dict("x" => FF_X, "y" => FF_Y, "type" => "bar", "name" => "Dict{String}")],
                "layout" => Dict("title" => Dict("text" => "Dict{String,Any}"),
                                 "margin" => Dict("l" => 40, "r" => 20, "t" => 40, "b" => 30)))),
    ("dict_symbol", "Dict{Symbol,Any}",
     () -> Dict(:data => [Dict(:x => FF_X, :y => FF_Y, :type => "scatter", :mode => "markers",
                               :marker => Dict(:size => 14))],
                :layout => Dict(:title => Dict(:text => "Dict{Symbol,Any}"),
                                :margin => Dict(:l => 40, :r => 20, :t => 40, :b => 30)))),
    ("plotlybase_plot", "PlotlyBase.Plot (Plot)",
     () -> Plot(scatter(x = FF_X, y = FF_Y, mode = "lines", line_shape = "spline", name = "Plot"),
                fig_layout("PlotlyBase.Plot via Plot(...)"))),
    ("plotlyjs_syncplot", "PlotlyJS.SyncPlot (plot)",
     () -> plot(bar(x = FF_X, y = FF_Y, marker_color = "indianred"), fig_layout("PlotlyJS.SyncPlot via plot(...)"))),
    ("dataframe_api", "PlotlyJS DataFrame API",
     () -> Plot(filter(:year => >=(1990), filter(:continent => ==("Americas"), gapminder_df())),
                x = :year, y = :lifeExp, color = :country, kind = "scatter", mode = "lines",
                Layout(title_text = "Plot(df, x=:year, y=:lifeExp, color=:country)", margin = TIGHT_MARGIN))),
    ("attr_layout", "Layout with attr() and underscore keys",
     () -> Plot([scatter(x = FF_X, y = FF_Y, marker_symbol = "diamond", marker_size = 12, mode = "markers")],
                Layout(title_text = "attr() / xaxis_title underscore expansion", xaxis_title = "x",
                       yaxis = attr(title = "y", gridcolor = "lightgray"), margin = TIGHT_MARGIN))),
    ("legacy_title", "Legacy string title",
     () -> Plot(scatter(x = FF_X, y = FF_Y), Layout(title = "Legacy layout.title as a plain string",
                                                    margin = TIGHT_MARGIN))),
    ("json3_object", "JSON3.Object (parsed JSON)",
     () -> JSON3.read("""{"data":[{"x":[1,2,3,4,5],"y":[2,6,3,8,5],"type":"scatter","fill":"tozeroy"}],
                          "layout":{"title":{"text":"JSON3.read(json string)"},
                                    "margin":{"l":40,"r":20,"t":40,"b":30}}}""")),
    ("latex", "LaTeX (mathjax)",
     () -> Plot(scatter(x = FF_X, y = FF_X .^ 2, name = L"y = x^2"),
                fig_layout(L"\text{LaTeX: } \int_0^x t\,dt = \frac{x^2}{2}";
                           xaxis_title = L"\alpha", yaxis_title = L"\beta^2"))),
    ("plots_jl", "Plots.jl (plotly backend)", () -> ff_plots_jl_figure()),
    ("empty", "Empty figure (data = [])", () -> (data = [], layout = (title = (text = "Empty figure",),))),
]

"""
    ff_plots_jl_figure()

A Plots.jl figure with the plotly backend. DashBase ships an extension that
converts it, but with recent Plots.jl versions that extension can throw. In that
case fall back to Plots' own plotly conversion and report the error, so the
page still renders and the problem is visible.
"""
function ff_plots_jl_figure()
    p = Plots.plot(FF_X, FF_Y; title = "Plots.jl, plotly backend", label = "Plots.jl", linewidth = 3, marker = :circle)
    try
        return Dash.DashBase.to_dash(p)
    catch err
        @warn "DashBase could not convert a Plots.jl figure; falling back to Plots.plotly_series" exception = err maxlog = 1
        return Dict(:data => Plots.plotly_series(p), :layout => Plots.plotly_layout(p),
                    :_conversion_error => sprint(showerror, err))
    end
end

function ff_conversion_note()
    fig = ff_plots_jl_figure()
    err = fig isa AbstractDict ? get(fig, :_conversion_error, nothing) : nothing
    isnothing(err) && return dbc_alert("DashBase converted the Plots.jl figure natively.", color = "success",
                                       id = "ff-plots-status", className = "small")
    return dbc_alert([html_strong("DashBase's Plots.jl extension failed, fallback used: "), html_code(first(err, 200))],
                     color = "warning", id = "ff-plots-status", className = "small")
end

strip_private(fig) = fig isa AbstractDict ? Dict(k => v for (k, v) in fig if k != :_conversion_error) : fig

function figure_formats_layout(query)
    cards = [
        section(label, dcc_graph(id = "ff-static-$key", figure = strip_private(make()),
                                 mathjax = key == "latex", style = Dict("height" => "300px"));
                features = ["static layout"])
        for (key, label, make) in FIGURE_FORMATS
    ]
    return html_div() do
        page_header("Figure formats",
            "The same kind of chart expressed in every Julia representation `dcc_graph` accepts. " *
            "Each one is rendered in the initial layout and again through a callback.";
            icon = "bi-braces"),
        ff_conversion_note(),
        section("Through a callback",
                description = "Pick a representation; a callback returns it as the `figure` output, and the " *
                              "serialized JSON size is shown next to it.",
                features = ["callback output", "to_dash", "JSON3 serialization"]) do
            dbc_row(className = "g-3") do
                dbc_col(md = 4) do
                    dbc_radioitems(id = "ff-format", value = "namedtuple",
                                   options = [(label = label, value = key) for (key, label, _) in FIGURE_FORMATS]),
                    html_div(id = "ff-format-info", className = "small text-muted mt-2")
                end,
                dbc_col(md = 8) do
                    dcc_graph(id = "ff-dynamic", mathjax = true, style = Dict("height" => "360px"))
                end
            end
        end,
        dbc_row([dbc_col(c, xs = 12, md = 6, xl = 4) for c in cards])
    end
end

function figure_formats_callbacks!(app)
    callback!(app, Output("ff-dynamic", "figure"), Output("ff-format-info", "children"),
              Input("ff-format", "value")) do key
        idx = findfirst(f -> f[1] == key, FIGURE_FORMATS)
        isnothing(idx) && throw(PreventUpdate())
        _, label, make = FIGURE_FORMATS[idx]
        fig = strip_private(make())
        bytes = length(JSON3.write(Dash.DashBase.to_dash(fig)))
        info = [html_strong(label), html_br(), "Julia type: ", html_code(string(typeof(fig))), html_br(),
                "JSON size: ", html_code("$bytes bytes")]
        return fig, info
    end
    return nothing
end

register_page!(Page(
    path = "/plots/formats", name = "Figure formats", icon = "bi-braces", group = "Plotly",
    description = "NamedTuple, Dict, PlotlyBase.Plot, PlotlyJS.SyncPlot, DataFrame API, JSON3, LaTeX, Plots.jl.",
    layout = figure_formats_layout, register_callbacks! = figure_formats_callbacks!,
))
