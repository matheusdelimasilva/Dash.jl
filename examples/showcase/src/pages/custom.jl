# Your own components: a Julia-only widget, and a React component in one JavaScript file.

# [measure]
const UNITS = Dict(
    "Length" => ["mm" => 0.001, "cm" => 0.01, "m" => 1.0, "in" => 0.0254, "ft" => 0.3048],
    "Mass" => ["kg" => 1.0, "g" => 0.001, "lb" => 0.45359237],
    "Pressure" => ["bar" => 1e5, "kPa" => 1e3, "MPa" => 1e6, "psi" => 6894.757],
)
const BASE_UNIT = Dict("Length" => "m", "Mass" => "kg", "Pressure" => "Pa")

"A number with a choice of units, and the value in SI units underneath."
function measure(name, quantity; value = 1)
    units = first.(UNITS[quantity])
    id(part) = (type = "measure-$part", quantity = quantity, name = name)
    return html_div(className = "measure", [
        html_div(name, className = "field-label"),
        html_div(className = "measure-row", [
            dcc_input(id = id("number"), type = "number", value = value),
            dcc_dropdown(id = id("unit"), options = units, value = units[1], clearable = false),
        ]),
        html_small(id = id("si")),
    ])
end

"Call once per app. Serves every `measure` on every page, including ones added later."
function register_measure!(app)
    same(part) = (type = "measure-$part", quantity = MATCH, name = MATCH)
    callback!(app, Output(same("si"), "children"),
              Input(same("number"), "value"), Input(same("unit"), "value")) do number, unit
        quantity = callback_context().outputs_list[1].id.quantity
        isnothing(number) && return "Enter a number"
        si = number * Dict(UNITS[quantity])[unit]
        return "= $(si < 1000 ? round(si; sigdigits = 5) : commas(si)) $(BASE_UNIT[quantity])"
    end
end
# [/measure]

"How a spring and damper answer a sudden push, for a damping ratio `z`."
function settling_figure(z)
    t = range(0, 20, length = 240)
    y = map(t) do s
        z < 0.999 && (w = sqrt(1 - z^2); return 1 - exp(-z * s) * (cos(w * s) + z / w * sin(w * s)))
        z < 1.001 && return 1 - exp(-s) * (1 + s)
        w = sqrt(z^2 - 1)
        return 1 - exp(-z * s) * (cosh(w * s) + z / w * sinh(w * s))
    end
    return (data = [(type = "scatter", mode = "lines", x = t, y = round.(y; digits = 4), line = (color = GREEN, width = 3), hovertemplate = "%{y:.2f} at %{x:.1f} s<extra></extra>")],
            layout = chart_layout(xtitle = "Time (s)", ytitle = "Position", yaxis = (range = [0, 2],), shapes = [merge(limit_line(1), (line = (color = "#b9c6bb", width = 1, dash = "dot"),))]))
end

custom_layout(; _...) = page(
    "Make your own components",
    "There are two ways. Start with Julia only: it covers most needs. Write JavaScript when you need something the browser has to draw or handle itself.",
    feature(
        "With Julia only",
        "Each of these is the same Julia function, called with a different name and quantity. Change a number or a unit, then add more. New ones work immediately.",
        html_div([measure("Beam", "Length"; value = 1200), measure("Load", "Mass"; value = 75), measure("Supply", "Pressure"; value = 6)],
                 id = "measures", className = "measures"),
        html_div(className = "controls", [
            field("Add another", dcc_dropdown(id = "measure-kind", options = sort(collect(keys(UNITS))), value = "Length", clearable = false)),
            button("Add", "measure-add"),
        ]);
        then = "Possible, but the pieces got in each other's way: shared outputs were forbidden, and changing one item meant rebuilding the list.",
        now = "One callback serves all copies, and `Patch` adds a new copy without touching the others.",
        how = how("measure",
            "1. Write a function that returns ordinary components.\n" *
            "2. Give the parts ids that are named tuples: what the part is, and which copy it belongs to.\n" *
            "3. Register one callback with `MATCH` in place of the copy. Dash runs it for the copy that changed.",
            code("measure"),
            "To add a copy while the app runs, append it. The callback above picks it up by itself:",
            code("measure-add"),
            "**Good to know**: put the function and its `register_` function in a package, and any app in your team can use the widget."),
    ),
    feature(
        "With one JavaScript file",
        "Dash has no rotary knob, so this app brings its own. Drag it up or down, or use the arrow keys. Each move runs a Julia callback that redraws the chart.",
        html_div(className = "versus narrow-left", [
            dial(id = "damping", value = 0.2, min = 0.05, max = 1.5, step = 0.05, label = "Damping ratio"),
            chart("settling", settling_figure(0.2); height = 300),
        ]);
        then = "Custom components had to work with React 16, from 2020.",
        now = "Dash.jl runs React 18.3, so current React code and libraries work.",
        how = how("dial",
            "**1. Write the component.** It is a function that receives its props. Call `setProps` to send a new value to Julia. " *
            "This one is written without a build step, so there is nothing to install.",
            code("dial-js"; lang = "javascript"),
            "**2. Describe it to Julia.** List its props and register the file.",
            code("dial-jl"),
            "**3. Use it** like any other component:",
            code_text("""dial(id = "damping", value = 0.2, min = 0.05, max = 1.5, step = 0.05,
                 label = "Damping ratio")"""; id = "dial-use"),
            code("dial-callback"),
            "**Good to know**\n\n" *
            "- For a large component, or one that uses npm libraries, use Plotly's `dash-component-boilerplate` with a normal build. " *
            "`DashAgGrid.jl` is an example of the result.\n" *
            "- Components written for 1.5 that read `props.loading_state` need a small change, because Dash no longer sends it."),
    ),
)

function custom_callbacks!(app)
    register_measure!(app)

    # [measure-add]
    callback!(app, Output("measures", "children"), Input("measure-add", "n_clicks"),
              State("measure-kind", "value"); prevent_initial_call = true) do n, quantity
        list = Patch()
        push!(list, measure("$quantity $n", quantity))
        return list
    end
    # [/measure-add]

    # [dial-callback]
    callback!(app, Output("settling", "figure"), Input("damping", "value");
              prevent_initial_call = true) do ratio
        settling_figure(ratio)
    end
    # [/dial-callback]
end
