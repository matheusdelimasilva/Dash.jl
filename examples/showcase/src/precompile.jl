# Run the pages and callbacks once while the package is being installed, so that the first click
# of a visitor does not wait for Julia to compile them.
using PrecompileTools: @setup_workload, @compile_workload

"Send a callback request the way the browser does. Each input is `(id, property, value)`."
function ask(handler, app, output, inputs, state = []; changed = first(inputs))
    deps = app.callbacks[Symbol(output)].dependencies
    outputs = [(id = o.id, property = o.property) for o in deps.output]
    part(list) = [(id = i, property = p, value = v) for (i, p, v) in list]
    body = Dash.JSON3.write((output = output, outputs = deps.multi_out ? outputs : outputs[1], inputs = part(inputs),
                             state = part(state), changedPropIds = ["$(changed[1]).$(changed[2])"]))
    return handler(Dash.HTTP.Request("POST", "/_dash-update-component", ["Content-Type" => "application/json"], body))
end

@setup_workload begin
    @compile_workload begin
        app = make_app()
        handler = Dash.make_handler(app)
        for path in ("/", "/_dash-layout", "/_dash-dependencies", "/jobs", "/status", "/health")
            handler(Dash.HTTP.Request("GET", path))
        end
        for page in (home_layout, live_layout, jobs_layout, updates_layout, callbacks_layout, pages_layout,
                     components_layout, custom_layout, connect_layout, upgrade_layout)
            Dash.JSON3.write(page())
        end
        reaction = Reaction()
        advance!(reaction, "Coral", 2)
        picture(reaction)
        fit = improve(FIRST_GUESS, measurement(1))
        Dash.JSON3.write(fit_figure(measurement(1), fit))
        Dash.JSON3.write(gap_figure(FIRST_LOOK))

        figure = Dash.JSON3.read(Dash.JSON3.write(big_figure()))
        ask(handler, app, "beat-echo.children", [("beat", "n_intervals", 1)])
        ask(handler, app, "big-chart.figure", [("move-new", "n_clicks", 1)], [("move-old", "n_clicks", 0)])
        for key in keys(app.callbacks)
            startswith(string(key), "big-chart.figure@") || continue
            ask(handler, app, string(key), [("move-old", "n_clicks", 1)], [("move-new", "n_clicks", 0), ("big-chart", "figure", figure)])
        end
        ask(handler, app, "items.children", [("item-add", "n_clicks", 1)], [("item", "value", "x")])
        ask(handler, app, "sag.children", [("load", "value", 40), ("span", "value", 6)])
        ask(handler, app, "settling.figure", [("damping", "value", 0.3)])
        ask(handler, app, "grid-total.children", [("grid", "virtualRowData", PARTS[1:3])])
    end
end
