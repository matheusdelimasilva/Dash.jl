# Small updates: move one line in a 60,000-point chart, by resending the chart and with Patch.

const LOAD = let rng = Xoshiro(7), level = 0.0
    map(1:60_000) do i
        level = 0.995level + 0.35randn(rng)
        round(62 + 14sin(2pi * i / 8600) + 5sin(2pi * i / 1440) + level; digits = 2)
    end
end
const LIMITS = [95, 80, 88, 70]

limit_line(y) = (type = "line", xref = "paper", x0 = 0, x1 = 1, y0 = y, y1 = y, line = (color = PURPLE, width = 3))

big_figure() = (
    data = [(type = "scattergl", mode = "lines", x = collect(1:60_000), y = LOAD, line = (color = GREEN, width = 1),
             hovertemplate = "Reading %{x}: %{y} kW<extra></extra>")],
    layout = chart_layout(xtitle = "Reading", ytitle = "Load (kW)", yaxis = (range = [25, 110],), shapes = [limit_line(LIMITS[1])]),
)

function cost(name, id, colour)
    html_div(className = "cost", [
        html_h3(name),
        html_div(html_div(id = "$id-bar", style = (width = "0%", background = colour)), className = "bar"),
        html_p("Not tried yet", id = "$id-text", className = "note", role = "status"),
        dcc_store(id = "$id-cost"),
    ])
end

updates_layout(; _...) = page(
    "Change one part of a big chart",
    "Changing a title, a colour or one row should not cost as much as drawing everything again.",
    feature(
        "Move the limit line",
        "This chart holds 60,000 readings. Both buttons do the same thing: they move the purple line. " *
        "Watch how much data travels between the browser and Julia each time (sizes are before compression).",
        html_div(className = "controls", [
            button("Move it by resending the chart", "move-old"; kind = "quiet"),
            button("Move it by sending the change", "move-new"),
        ]),
        chart("big-chart", big_figure(); height = 340),
        html_div(className = "versus", [cost("Resending the chart", "old", PURPLE), cost("Sending the change", "new", GREEN)]);
        then = "To change one detail from Julia, the browser uploaded the figure, you edited it, and the whole figure came back.",
        now = "Return a `Patch` that describes the change. The page applies it to what it already has.",
        how = how("patch",
            "Create a `Patch()`, change it as if it were the figure, and return it. Nothing needs to be uploaded first, " *
            "because the page applies the change to its own copy.",
            code("patch"),
            "It works on any property, not only figures: the rows of a table, a list of children, the options of a dropdown.",
            code_text("""
                patch = Patch()
                push!(patch["data"], new_trace)              # add to the end (pushfirst! adds to the start)
                patch["data"][1]["name"] = "Baseline"        # change one value; the first item is 1, the last is -1
                patch["layout"]["title"]["font"]["size"] += 2
                delete!(patch["data"], 3)
                merge!(patch["layout"], (showlegend = true,))"""; id = "patch-more", title = "More things a Patch can do"),
            "**Good to know**\n\n" *
            "- You cannot read from a `Patch`. It is a list of changes, and Julia does not know the current values.\n" *
            "- The two buttons share one chart, which 1.5 did not allow either. See [Callbacks](/callbacks)."),
    ),
)

function updates_callbacks!(app)
    # [patch]
    callback!(app, Output("big-chart", "figure"), Input("move-new", "n_clicks"), State("move-old", "n_clicks");
              prevent_initial_call = true) do clicks, other_clicks
        limit = LIMITS[mod1(clicks + other_clicks + 1, 4)]
        patch = Patch()
        patch["layout"]["shapes"][1]["y0"] = limit
        patch["layout"]["shapes"][1]["y1"] = limit
        return patch
    end
    # [/patch]

    callback!(app, Output("big-chart", "figure"; allow_duplicate = true),
              Input("move-old", "n_clicks"), State("move-new", "n_clicks"), State("big-chart", "figure");
              prevent_initial_call = true) do clicks, other_clicks, figure
        limit = LIMITS[mod1(clicks + other_clicks + 1, 4)]
        shape = merge(copy(figure.layout.shapes[1]), Dict(:y0 => limit, :y1 => limit))
        return Dict(:data => figure.data, :layout => merge(copy(figure.layout), Dict(:shapes => [shape])))
    end

    for id in ("old", "new")
        callback!(ClientsideFunction("showcase", "cost"), app,
                  Output("$id-bar", "style"), Output("$id-text", "children"), Input("$id-cost", "data"), State("$id-bar", "style");
                  prevent_initial_call = true)
    end
end
