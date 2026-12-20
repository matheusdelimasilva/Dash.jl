# /callbacks — the callback system: every dependency shape and helper Dash.jl offers.

const CB_CITIES = Dict(
    "Brazil" => ["São Paulo", "Rio de Janeiro", "Belo Horizonte"],
    "Japan" => ["Tokyo", "Osaka", "Kyoto"],
    "Kenya" => ["Nairobi", "Mombasa"],
    "Norway" => ["Oslo", "Bergen", "Trondheim", "Tromsø"],
)

"Julia values returned from a callback to check how each one is serialized."
const CB_VALUE_TYPES = [
    ("string", "String", () -> "héllo wörld ✓"),
    ("int", "Int64", () -> 42),
    ("bigint", "Int64 (> 2^53)", () -> 2^60),
    ("float", "Float64", () -> 3.14159),
    ("bool", "Bool", () -> true),
    ("nothing", "nothing", () -> nothing),
    ("vector", "Vector{Int}", () -> [1, 2, 3]),
    ("matrix", "Vector of vectors", () -> [[1, 2], [3, 4]]),
    ("tuple", "Tuple", () -> (1, "two", 3.0)),
    ("namedtuple", "NamedTuple", () -> (a = 1, b = "two", c = [3])),
    ("dict", "Dict{String,Any}", () -> Dict("a" => 1, "nested" => Dict("b" => [true, false]))),
    ("symbol", "Symbol", () -> :a_symbol),
    ("date", "Date", () -> Date(2024, 2, 29)),
    ("datetime", "DateTime", () -> DateTime(2024, 2, 29, 13, 45, 30)),
    ("range", "UnitRange", () -> 1:5),
    ("missing_in_vec", "Vector with nothing", () -> [1, nothing, 3]),
]

cb_item(index) = dbc_card(className = "mb-2", id = (type = "cb-item-card", index = index)) do
    dbc_cardbody(className = "py-2") do
        dbc_row(className = "g-2 align-items-center") do
            dbc_col(dbc_input(id = (type = "cb-item-input", index = index), value = "item $index", size = "sm"), md = 5),
            dbc_col(html_small("", id = (type = "cb-item-upper", index = index)), md = 3),
            dbc_col(html_small("", id = (type = "cb-item-cumulative", index = index), className = "text-muted"), md = 3),
            dbc_col(dbc_button(html_i(className = "bi bi-x-lg"), id = (type = "cb-item-remove", index = index),
                               color = "link", size = "sm", n_clicks = 0), md = 1)
        end
    end
end

function callbacks_layout(query)
    return html_div() do
        page_header("Callbacks",
            "Inputs, outputs, state, chaining, PreventUpdate, no_update, callback_context, pattern matching, " *
            "clientside callbacks, intervals, stores and error handling.";
            icon = "bi-arrow-left-right"),
        grid2(
            section("Basic input → output", features = ["Input", "Output", "dcc_input"]) do
                dbc_input(id = "cb-basic-input", value = "Type here", type = "text"),
                html_div(id = "cb-basic-output", className = "mt-2 fw-bold")
            end,
            section("Multiple inputs and outputs", features = ["flat syntax", "multi-output", "Tuple return"]) do
                dcc_dropdown(id = "cb-multi-op", options = ["add", "multiply", "power"], value = "add", clearable = false),
                dcc_slider(id = "cb-multi-a", min = 0, max = 10, step = 1, value = 3),
                dcc_slider(id = "cb-multi-b", min = 0, max = 10, step = 1, value = 4),
                html_div(["Result: ", html_code(id = "cb-multi-result")]),
                html_div(["Expression: ", html_code(id = "cb-multi-expr")])
            end,
            section("State and buttons", features = ["State", "n_clicks", "dbc_inputgroup"]) do
                dbc_inputgroup() do
                    dbc_input(id = "cb-state-input", placeholder = "Only sent when you press Submit"),
                    dbc_button("Submit", id = "cb-state-submit", n_clicks = 0, color = "primary")
                end,
                html_div(id = "cb-state-output", className = "mt-2")
            end,
            section("Chained callbacks", features = ["options as output", "value as output", "chain"]) do
                dbc_row(className = "g-2") do
                    dbc_col(dcc_dropdown(id = "cb-chain-country", options = sort(collect(keys(CB_CITIES))),
                                         value = "Brazil", clearable = false), md = 6),
                    dbc_col(dcc_dropdown(id = "cb-chain-city", clearable = false), md = 6)
                end,
                html_div(id = "cb-chain-output", className = "mt-2")
            end,
            section("PreventUpdate and no_update", features = ["PreventUpdate", "no_update", "partial update"]) do
                dbc_input(id = "cb-prevent-input", type = "number", value = 2, step = 1),
                html_small("Even numbers update both outputs. Odd numbers update only the second one (no_update). " *
                           "Negative numbers raise PreventUpdate.", className = "text-muted"),
                html_div(["Even-only output: ", html_code("", id = "cb-prevent-even")]),
                html_div(["Always output: ", html_code("", id = "cb-prevent-always")])
            end,
            section("callback_context", features = ["triggered", "inputs", "states", "outputs_list"]) do
                dbc_buttongroup() do
                    dbc_button("Button A", id = "cb-ctx-a", n_clicks = 0, color = "primary", outline = true),
                    dbc_button("Button B", id = "cb-ctx-b", n_clicks = 0, color = "primary", outline = true),
                    dbc_button("Button C", id = "cb-ctx-c", n_clicks = 0, color = "primary", outline = true)
                end,
                dbc_input(id = "cb-ctx-state", value = "a state value", size = "sm", className = "mt-2"),
                html_div(["Last triggered: ", html_strong("none", id = "cb-ctx-last")], className = "mt-2"),
                output_pre("cb-ctx-output")
            end,
            section("prevent_initial_call", features = ["prevent_initial_call=true"]) do
                dbc_button("Click me", id = "cb-pic-btn", n_clicks = 0, size = "sm"),
                html_div("Not called yet: this text comes from the layout.", id = "cb-pic-output", className = "mt-2")
            end,
            section("Circular callback", features = ["same component as Input and Output", "sync"]) do
                dcc_slider(id = "cb-circ-slider", min = 0, max = 100, step = 1, value = 25,
                           marks = Dict("0" => "0", "50" => "50", "100" => "100")),
                dbc_input(id = "cb-circ-input", type = "number", min = 0, max = 100, value = 25)
            end,
        ),
        section("Pattern-matching callbacks", features = ["ALL", "MATCH", "ALLSMALLER", "dict ids", "dynamic children"]) do
            dbc_button([html_i(className = "bi bi-plus-lg me-1"), "Add item"], id = "cb-pm-add", n_clicks = 0,
                       size = "sm", className = "mb-2"),
            html_div([cb_item(1), cb_item(2)], id = "cb-pm-container"),
            html_div(["ALL summary: ", html_code("", id = "cb-pm-summary")])
        end,
        grid2(
            section("Clientside callbacks", features = ["ClientsideFunction", "inline JS", "multi-output", "dash_clientside.callback_context"]) do
                dbc_input(id = "cb-cs-input", value = "clientside", className = "mb-2"),
                html_div(["Reversed (assets ClientsideFunction): ", html_code(id = "cb-cs-reversed")]),
                html_div(["Length: ", html_code(id = "cb-cs-length")]),
                html_div(["Triggered (inline JS): ", html_code(id = "cb-cs-triggered")])
            end,
            section("dcc_interval", features = ["n_intervals", "max_intervals", "disabled"]) do
                dcc_interval(id = "cb-interval", interval = 1000, n_intervals = 0, max_intervals = 30),
                html_div(["Ticks: ", html_strong("0", id = "cb-interval-count"), " / 30"]),
                dbc_switch(id = "cb-interval-paused", label = "Paused", value = false)
            end,
            section("dcc_store", features = ["memory", "session", "local", "modified_timestamp", "clear_data"]) do
                dbc_inputgroup(size = "sm", className = "mb-2") do
                    dbc_input(id = "cb-store-input", placeholder = "Value to store"),
                    dbc_button("Save", id = "cb-store-save", n_clicks = 0),
                    dbc_button("Clear local", id = "cb-store-clear", n_clicks = 0, color = "secondary")
                end,
                dcc_store(id = "cb-store-memory", storage_type = "memory"),
                dcc_store(id = "cb-store-session", storage_type = "session"),
                dcc_store(id = "cb-store-local", storage_type = "local"),
                output_pre("cb-store-output")
            end,
            section("Return value serialization", features = ["JSON3", "Date", "Symbol", "Tuple", "NamedTuple"]) do
                dcc_dropdown(id = "cb-types-select", value = "string", clearable = false,
                             options = [(label = label, value = key) for (key, label, _) in CB_VALUE_TYPES]),
                dcc_store(id = "cb-types-store"),
                html_div(["As seen by the browser (JSON.stringify): "], className = "small mt-2"),
                output_pre("cb-types-output")
            end,
            section("Components returned from callbacks", features = ["children output", "nested components"]) do
                dcc_slider(id = "cb-components-n", min = 0, max = 6, step = 1, value = 3),
                html_div(id = "cb-components-output", className = "d-flex flex-wrap gap-2 mt-2")
            end,
            section("Errors and navigation", features = ["exception in callback", "dcc_location pathname output"]) do
                dbc_button("Raise an error in a callback", id = "cb-error-btn", n_clicks = 0, color = "danger",
                           size = "sm", className = "me-2"),
                dbc_button("Navigate to /plots/basic from a callback", id = "cb-nav-btn", n_clicks = 0,
                           color = "secondary", size = "sm"),
                html_div("The error shows in the dev tools UI when debug is on; the output stays unchanged.",
                         id = "cb-error-output", className = "small text-muted mt-2"),
                dcc_location(id = "cb-nav-location", refresh = false)
            end,
            section("n_clicks_timestamp (legacy pattern)", features = ["n_clicks_timestamp", "html_button"]) do
                html_button("First", id = "cb-ts-a", n_clicks = 0, className = "btn btn-outline-dark btn-sm me-2"),
                html_button("Second", id = "cb-ts-b", n_clicks = 0, className = "btn btn-outline-dark btn-sm"),
                html_div("No clicks yet", id = "cb-ts-output", className = "mt-2")
            end,
        )
    end
end

"Parse a pattern-matching prop_id like `{\"index\":2,\"type\":\"x\"}.n_clicks`."
function parse_prop_id(prop_id::AbstractString)
    id_part, prop = rsplit(prop_id, "."; limit = 2)
    id = startswith(id_part, "{") ? JSON3.read(id_part) : id_part
    return id, prop
end

function callbacks_callbacks!(app)
    callback!(app, Output("cb-basic-output", "children"), Input("cb-basic-input", "value")) do value
        return "You typed: $(something(value, ""))"
    end

    callback!(app, Output("cb-multi-result", "children"), Output("cb-multi-expr", "children"),
              Input("cb-multi-op", "value"), Input("cb-multi-a", "value"), Input("cb-multi-b", "value")) do op, a, b
        result, sym = op == "add" ? (a + b, "+") : op == "multiply" ? (a * b, "×") : (a^b, "^")
        return string(result), "$a $sym $b"
    end

    callback!(app, Output("cb-state-output", "children"), Input("cb-state-submit", "n_clicks"),
              State("cb-state-input", "value"); prevent_initial_call = true) do n, value
        return dbc_alert("Submitted #$n: $(something(value, "(empty)"))", color = "info", className = "py-2 mb-0")
    end

    callback!(app, Output("cb-chain-city", "options"), Input("cb-chain-country", "value")) do country
        return [(label = c, value = c) for c in CB_CITIES[country]]
    end
    callback!(app, Output("cb-chain-city", "value"), Input("cb-chain-city", "options")) do options
        return isempty(options) ? nothing : options[1][:value]
    end
    callback!(app, Output("cb-chain-output", "children"), Input("cb-chain-country", "value"),
              Input("cb-chain-city", "value")) do country, city
        return "$(something(city, "?")) is a city in $country"
    end

    callback!(app, Output("cb-prevent-even", "children"), Output("cb-prevent-always", "children"),
              Input("cb-prevent-input", "value")) do value
        (isnothing(value) || value < 0) && throw(PreventUpdate())
        return iseven(value) ? (string(value), string(value)) : (no_update(), string(value))
    end

    callback!(app, Output("cb-ctx-output", "children"), Output("cb-ctx-last", "children"),
              Input("cb-ctx-a", "n_clicks"), Input("cb-ctx-b", "n_clicks"), Input("cb-ctx-c", "n_clicks"),
              State("cb-ctx-state", "value")) do a, b, c, state
        ctx = callback_context()
        info = (
            triggered = ctx.triggered,
            inputs = ctx.inputs,
            states = ctx.states,
            outputs_list = ctx.outputs_list,
            args = (a = a, b = b, c = c, state = state),
        )
        last = isempty(ctx.triggered) ? "none (initial call)" : ctx.triggered[1].prop_id
        return pretty(info), last
    end

    callback!(app, Output("cb-pic-output", "children"), Input("cb-pic-btn", "n_clicks");
              prevent_initial_call = true) do n
        return "Called $n time(s). The initial call was prevented."
    end

    callback!(app, Output("cb-circ-slider", "value"), Output("cb-circ-input", "value"),
              Input("cb-circ-slider", "value"), Input("cb-circ-input", "value")) do slider, input
        trig = callback_context().triggered
        value = !isempty(trig) && trig[1].prop_id == "cb-circ-input.value" ? input : slider
        value = isnothing(value) ? 0 : value
        return value, value
    end

    # --- pattern matching -------------------------------------------------
    callback!(app, Output("cb-pm-container", "children"),
              Input("cb-pm-add", "n_clicks"), Input((type = "cb-item-remove", index = ALL), "n_clicks"),
              State("cb-pm-container", "children"); prevent_initial_call = true) do add, removes, children
        trig = callback_context().triggered
        isempty(trig) && throw(PreventUpdate())
        id, _ = parse_prop_id(trig[1].prop_id)
        children = collect(Any, something(children, []))
        index_of(child) = child[:props][:id][:index]
        if id == "cb-pm-add"
            next = isempty(children) ? 1 : maximum(index_of, children) + 1
            push!(children, cb_item(next))
        else
            trig[1].value in (0, nothing) && throw(PreventUpdate())
            filter!(c -> !(c isa AbstractDict) || index_of(c) != id[:index], children)
        end
        return children
    end
    callback!(app, Output((type = "cb-item-upper", index = MATCH), "children"),
              Input((type = "cb-item-input", index = MATCH), "value")) do value
        return uppercase(something(value, ""))
    end
    callback!(app, Output((type = "cb-item-cumulative", index = MATCH), "children"),
              Input((type = "cb-item-input", index = MATCH), "value"),
              Input((type = "cb-item-input", index = ALLSMALLER), "value")) do value, previous
        total = sum(length(something(v, "")) for v in previous; init = 0) + length(something(value, ""))
        return "chars so far: $total"
    end
    callback!(app, Output("cb-pm-summary", "children"), Input((type = "cb-item-input", index = ALL), "value")) do values
        return "$(length(values)) item(s): " * join(something.(values, ""), " | ")
    end

    # --- clientside ---------------------------------------------------------
    callback!(ClientsideFunction("callbacks", "reverse_and_length"), app,
              Output("cb-cs-reversed", "children"), Output("cb-cs-length", "children"),
              Input("cb-cs-input", "value"))
    callback!("""
        function(value) {
            const ctx = window.dash_clientside.callback_context;
            return ctx.triggered.map(t => t.prop_id).join(', ') || '(initial)';
        }
        """, app, Output("cb-cs-triggered", "children"), Input("cb-cs-input", "value"))

    # --- interval -----------------------------------------------------------
    callback!(app, Output("cb-interval-count", "children"), Input("cb-interval", "n_intervals")) do n
        return string(n)
    end
    callback!(app, Output("cb-interval", "disabled"), Input("cb-interval-paused", "value")) do paused
        return paused === true
    end

    # --- stores -------------------------------------------------------------
    callback!(app, Output("cb-store-memory", "data"), Output("cb-store-session", "data"),
              Output("cb-store-local", "data"), Input("cb-store-save", "n_clicks"),
              State("cb-store-input", "value"); prevent_initial_call = true) do n, value
        payload = Dict("value" => value, "saved" => string(now()), "count" => n)
        return payload, payload, payload
    end
    callback!(app, Output("cb-store-local", "clear_data"), Input("cb-store-clear", "n_clicks");
              prevent_initial_call = true) do _
        return true
    end
    callback!(app, Output("cb-store-output", "children"),
              Input("cb-store-memory", "data"), Input("cb-store-session", "data"), Input("cb-store-local", "data"),
              Input("cb-store-local", "modified_timestamp")) do mem, ses, loc, ts
        return pretty((memory = mem, session = ses, var"local" = loc, local_modified_timestamp = ts))
    end

    # --- serialization ------------------------------------------------------
    callback!(app, Output("cb-types-store", "data"), Input("cb-types-select", "value")) do key
        idx = findfirst(t -> t[1] == key, CB_VALUE_TYPES)
        return (julia_type = CB_VALUE_TYPES[idx][2], value = CB_VALUE_TYPES[idx][3]())
    end
    callback!("""
        function(data) { return JSON.stringify(data, null, 2); }
        """, app, Output("cb-types-output", "children"), Input("cb-types-store", "data"))

    # --- dynamic components ------------------------------------------------
    callback!(app, Output("cb-components-output", "children"), Input("cb-components-n", "value")) do n
        colors = ["primary", "success", "danger", "warning", "info", "dark"]
        return [dbc_card(dbc_cardbody([html_h6("Card $i", className = "mb-1"),
                                       dbc_badge(colors[i], color = colors[i])]),
                         id = "cb-dynamic-card-$i", style = Dict("width" => "8rem"))
                for i in 1:something(n, 0)]
    end

    # --- errors and navigation ---------------------------------------------
    callback!(app, Output("cb-error-output", "children"), Input("cb-error-btn", "n_clicks");
              prevent_initial_call = true) do n
        error("Intentional error from the callbacks page (click #$n)")
    end
    callback!(app, Output("cb-nav-location", "pathname"), Input("cb-nav-btn", "n_clicks");
              prevent_initial_call = true) do _
        return "/plots/basic"
    end

    callback!(app, Output("cb-ts-output", "children"), Input("cb-ts-a", "n_clicks_timestamp"),
              Input("cb-ts-b", "n_clicks_timestamp"); prevent_initial_call = true) do ta, tb
        ta = something(ta, -1); tb = something(tb, -1)
        return ta > tb ? "First was clicked most recently ($ta)" : "Second was clicked most recently ($tb)"
    end
    return nothing
end

register_page!(Page(
    path = "/callbacks", name = "Callbacks", icon = "bi-arrow-left-right", group = "Dash",
    description = "State, chaining, PreventUpdate, no_update, callback_context, pattern matching, clientside, stores.",
    layout = callbacks_layout, register_callbacks! = callbacks_callbacks!,
))
