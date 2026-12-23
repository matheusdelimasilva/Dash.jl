# Callbacks with fewer rules: shared outputs, updates from anywhere, error handlers, named arguments.

const FIRST_ITEMS = ["Check the wiring diagram", "Order spare fuses"]

callbacks_layout(; _...) = page(
    "Let several callbacks update the same thing",
    "In 1.5 an output could belong to only one callback, so unrelated work tended to end up in one giant callback. " *
    "You can split those up now.",
    feature(
        "One list, three callbacks",
        "Add, Undo and Clear are separate callbacks that all write to this list, and all three also write the status line. " *
        "Try adding an empty item to see what happens when a callback fails.",
        html_div(className = "controls", [
            field("New item", dcc_input(id = "item", value = "Label the panel", autoComplete = "off")),
            button("Add", "item-add"),
            button("Undo last", "item-undo"; kind = "quiet"),
            button("Clear", "item-clear"; kind = "quiet"),
        ]),
        html_p("Two items to start with.", id = "item-status", className = "note", role = "status"),
        html_ol(html_li.(FIRST_ITEMS), id = "items", className = "items");
        then = "A second callback for the same output was an error at startup. If a callback failed, the page showed " *
               "nothing and the user was left guessing.",
        now = "Callbacks can share an output, update any component with `set_props`, and turn an error into a message.",
        how = how("rules",
            "- **Share an output.** Mark every callback after the first with `allow_duplicate = true`.\n" *
            "- **Update anything.** `set_props(id, (prop = value,))` changes any component, without listing it as an output.\n" *
            "- **Handle errors.** `on_error` receives the error. Use it to tell the user what went wrong. " *
            "Set it once for the whole app with `dash(on_error = ...)`.\n" *
            "- **Show that something is running.** `running` lists what to change during the callback and what to change it back to.",
            code("shared-output"),
            "**Good to know**\n\n" *
            "- A callback with `allow_duplicate` also needs `prevent_initial_call = true`, because Dash could not say which one should run first.\n" *
            "- A callback no longer needs an output at all, which suits logging and saving."),
    ),
    feature(
        "Arguments with names",
        "Move any slider. The callback receives its inputs by name, returns its outputs by name, and knows which input changed.",
        html_div(className = "controls three", [
            field("Width (mm)", dcc_slider(id = "box-w", min = 10, max = 100, value = 60, marks = nothing)),
            field("Height (mm)", dcc_slider(id = "box-h", min = 10, max = 100, value = 35, marks = nothing)),
            field("Depth (mm)", dcc_slider(id = "box-d", min = 10, max = 100, value = 80, marks = nothing)),
        ]),
        html_dl(className = "facts", [
            html_div([html_dt("Volume"), html_dd(id = "box-volume")]),
            html_div([html_dt("Surface"), html_dd(id = "box-surface")]),
            html_div([html_dt("You changed"), html_dd(id = "box-changed")]),
        ]);
        then = "Arguments and results were matched by position. Adding an input in the middle meant recounting everything.",
        now = "Group inputs and outputs under names. The order stops mattering.",
        how = how("names",
            "Pass `inputs` and `outputs` as named groups. The function receives one argument with those names, and returns the same names as `outputs`.",
            code("named"),
            "`callback_context()` also tells you more than before: `triggered_id` is the id of what changed, " *
            "and `headers`, `cookies` and `remote` describe who is asking."),
    ),
)

function callbacks_callbacks!(app)
    # [shared-output]
    callback!(app, Output("items", "children"), Input("item-add", "n_clicks"), State("item", "value");
              prevent_initial_call = true,
              running = [(Output("item-add", "disabled"), true, false)],
              on_error = err -> set_props("item-status", (children = "Not added: $(err.msg)",))) do _, item
        isempty(strip(something(item, ""))) && error("type something first.")
        set_props("item-status", (children = "Added “$(item)”.",))
        list = Patch()
        push!(list, html_li(item))
        return list
    end

    callback!(app, Output("items", "children"; allow_duplicate = true), Input("item-undo", "n_clicks"),
              State("items", "children"); prevent_initial_call = true) do _, items
        isempty(items) && (set_props("item-status", (children = "Nothing left to undo.",)); return no_update())
        set_props("item-status", (children = "Removed the last item.",))
        list = Patch()
        delete!(list, -1)
        return list
    end

    callback!(app, Output("items", "children"; allow_duplicate = true), Input("item-clear", "n_clicks");
              prevent_initial_call = true) do _
        set_props("item-status", (children = "List cleared.",))
        return []
    end
    # [/shared-output]

    # [named]
    callback!(app;
        inputs = (width = Input("box-w", "value"), height = Input("box-h", "value"), depth = Input("box-d", "value")),
        outputs = (volume = Output("box-volume", "children"), surface = Output("box-surface", "children"),
                   changed = Output("box-changed", "children")),
    ) do box
        names = Dict("box-w" => "Width", "box-h" => "Height", "box-d" => "Depth")
        return (
            changed = get(names, callback_context().triggered_id, "Nothing yet"),
            volume = "$(round(Int, box.width * box.height * box.depth / 1000)) cm³",
            surface = "$(round(Int, 2 * (box.width * box.height + box.width * box.depth + box.height * box.depth) / 100)) cm²",
        )
    end
    # [/named]
end
