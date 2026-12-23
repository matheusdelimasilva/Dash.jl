# App for examples/DashApp/test/browser/component-props.mjs. Run from the repository root:
# PORT=8053 julia --project=. test/component_props/app.jl
include("fixture.jl")
DashBase.register_package(fixture_package())

const ITEMS = Dict(
    "omitted" => [(value = 1,), (value = 2, label = html_b("component", id = "item"))],
    "nothing" => [(value = 1, label = nothing), (value = 2, label = html_b("component", id = "item"))],
    "zero" => [(value = 1, label = 0), (value = 2, label = html_b("component", id = "item"))],
    "text" => [(value = 1, label = "one"), (value = 2, label = "two")],
)

icon(name) = html_button(name, id = name, n_clicks = 0)

app = dash(suppress_callback_exceptions = true)
app.layout = group(html_div([
    panel(
        id = "panel",
        icon = icon("first-icon"),
        loader = (label = html_i("loading", id = "loader-text"),),
        items = ITEMS["text"],
        options = ["plain", "strings"],
        slots = Dict("left" => html_b("left slot"), "right" => "right slot"),
        children = html_p("child"),
    ),
    html_button("update", id = "update"),
    html_button("replace", id = "replace"),
    html_button("remove", id = "remove"),
    (html_button(name, id = "items-$name") for name in ("omitted", "nothing", "zero", "text"))...,
    html_p("", id = "log"),
]))

callback!(n -> "updated", app, Output("first-icon", "children"), Input("update", "n_clicks"); prevent_initial_call = true)
callback!(app, Output("panel", "icon"), Input("replace", "n_clicks"), Input("remove", "n_clicks");
          prevent_initial_call = true) do _, _
    callback_context().triggered_id == "remove" ? nothing : icon("second-icon")
end
callback!(app, Output("panel", "items"), [Input("items-$name", "n_clicks") for name in ("omitted", "nothing", "zero", "text")]...;
          prevent_initial_call = true) do _...
    ITEMS[replace(callback_context().triggered_id, "items-" => "")]
end
callback!(n -> "first $n", app, Output("log", "children"), Input("first-icon", "n_clicks"); prevent_initial_call = true)
callback!(n -> "second $n", app, Output("log", "children"; allow_duplicate = true), Input("second-icon", "n_clicks"); prevent_initial_call = true)

run_server(app, get(ENV, "HOST", "127.0.0.1"), parse(Int, get(ENV, "PORT", "8053")))
