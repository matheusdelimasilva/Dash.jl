# /core — every Dash Core Components (dcc_*) component.

const CC_MARKDOWN = raw"""
### Markdown rendering

Supports **bold**, *italic*, ~~strikethrough~~, `inline code`, [links](/plots/basic) and lists:

1. ordered
2. lists
   - nested bullet

| Column | Aligned right |
|:-------|--------------:|
| a      | 1             |
| b      | 22            |

```julia
callback!(app, Output("out", "children"), Input("in", "value")) do v
    "You typed $v"
end
```

> Block quote with a footnote-style note.

Math (mathjax=true): $E = mc^2$ and

$$\sum_{k=1}^{n} k = \frac{n(n+1)}{2}$$

<span style="color:crimson">Raw HTML (dangerously_allow_html=true)</span>
"""

const CC_INPUT_TYPES = ["text", "number", "password", "email", "search", "tel", "url", "range", "hidden"]
const CC_LOADING_TYPES = ["default", "circle", "dot", "cube", "graph"]

"A `dcc_input` of the given HTML input type with type-appropriate defaults."
function cc_input(t)
    extra = t == "number" ? (min = 0, max = 10, step = 0.5, value = 3) :
            t == "range" ? (min = 0, max = 10, value = 7) : (value = "",)
    return dcc_input(; id = "cc-input-$t", type = t, className = "form-control form-control-sm",
                     placeholder = t, debounce = t == "text", extra...)
end

function cc_tab_content(tab)
    tab == "inputs" && return html_p("Inputs tab content, rendered by a callback.", id = "cc-tab-inputs-content")
    tab == "upload" && return html_p("Upload tab content (deep-linkable with /core?tab=upload).", id = "cc-tab-upload-content")
    tab == "markdown" && return dcc_markdown("Markdown **inside** a tab.", id = "cc-tab-markdown-content")
    return html_p("Unknown tab: $tab")
end

function core_components_layout(query)
    initial_tab = get(query, "tab", "inputs")
    today = Date(2024, 6, 15)
    return html_div() do
        page_header("Dash Core Components", "Every dcc_* component with its main properties wired to callbacks.";
                    icon = "bi-ui-checks"),
        grid2(
            section("Dropdown", features = ["single", "multi", "searchable", "disabled option", "search_value"]) do
                dcc_dropdown(id = "cc-dropdown-single", value = "MTL", clearable = true, placeholder = "Pick a city",
                    options = [
                        Dict("label" => "New York City", "value" => "NYC"),
                        Dict("label" => "Montréal", "value" => "MTL"),
                        Dict("label" => "San Francisco", "value" => "SF", "disabled" => true),
                    ]),
                dcc_dropdown(id = "cc-dropdown-multi", multi = true, value = ["a", "c"], searchable = true,
                             options = [(label = "Option $(uppercase(c))", value = string(c)) for c in 'a':'h'],
                             className = "mt-2"),
                output_pre("cc-dropdown-output")
            end,
            section("Sliders", features = ["dcc_slider", "dcc_rangeslider", "marks", "tooltip", "updatemode"]) do
                dcc_slider(id = "cc-slider", min = 0, max = 20, step = 0.5, value = 5,
                           marks = Dict(string(i) => Dict("label" => "$(i)°", "style" => Dict("color" => i > 15 ? "red" : "gray"))
                                        for i in 0:5:20),
                           tooltip = Dict("placement" => "bottom", "always_visible" => true), updatemode = "drag"),
                dcc_rangeslider(id = "cc-rangeslider", min = 0, max = 100, step = 5, value = [20, 60],
                                pushable = 10, allowCross = false, tooltip = Dict("placement" => "top")),
                dcc_slider(id = "cc-slider-vertical", min = 0, max = 10, value = 4, vertical = true,
                           verticalHeight = 120, marks = nothing),
                output_pre("cc-slider-output")
            end,
            section("Input types", features = ["text", "number", "password", "email", "range", "debounce", "n_submit"]) do
                dbc_row(className = "g-2") do
                    [dbc_col([html_label(t, className = "small"), cc_input(t)], md = 4) for t in CC_INPUT_TYPES]
                end,
                output_pre("cc-input-output")
            end,
            section("Textarea", features = ["dcc_textarea", "n_blur", "rows"]) do
                dcc_textarea(id = "cc-textarea", value = "Line one\nLine two", rows = 4,
                             style = Dict("width" => "100%")),
                output_pre("cc-textarea-output")
            end,
            section("Checklist & RadioItems", features = ["dcc_checklist", "dcc_radioitems", "inline", "disabled"]) do
                dcc_checklist(id = "cc-checklist", value = ["NYC"], inline = true,
                              options = [(label = " New York", value = "NYC"), (label = " Montréal", value = "MTL"),
                                         Dict("label" => " Disabled", "value" => "SF", "disabled" => true)],
                              labelStyle = Dict("marginRight" => "1rem")),
                dcc_radioitems(id = "cc-radioitems", value = "b", options = ["a", "b", "c"],
                               labelStyle = Dict("display" => "block")),
                output_pre("cc-check-output")
            end,
            section("Date pickers", features = ["DatePickerSingle", "DatePickerRange", "min/max", "display_format"]) do
                dcc_datepickersingle(id = "cc-date-single", date = string(today), display_format = "DD/MM/YYYY",
                                     min_date_allowed = string(today - Day(60)), max_date_allowed = string(today + Day(60)),
                                     first_day_of_week = 1, clearable = true),
                html_div(className = "mt-2") do
                    dcc_datepickerrange(id = "cc-date-range", start_date = string(today - Day(7)),
                                        end_date = string(today), minimum_nights = 1, with_portal = false,
                                        number_of_months_shown = 2)
                end,
                output_pre("cc-date-output")
            end,
            section("Upload", features = ["dcc_upload", "multiple", "contents (base64)", "last_modified"]) do
                dcc_upload(id = "cc-upload", multiple = true, className = "upload-zone",
                           children = html_div(["Drag and drop or ", html_a("select files", href = "#")])),
                html_div(id = "cc-upload-output", className = "mt-2")
            end,
            section("Download", features = ["dcc_download", "dcc_send_string", "dcc_send_bytes", "dcc_send_file"]) do
                dbc_buttongroup(size = "sm") do
                    dbc_button("Text (send_string)", id = "cc-dl-text", n_clicks = 0),
                    dbc_button("CSV (writer function)", id = "cc-dl-csv", n_clicks = 0),
                    dbc_button("Bytes (send_bytes)", id = "cc-dl-bytes", n_clicks = 0),
                    dbc_button("Asset file (send_file)", id = "cc-dl-file", n_clicks = 0)
                end,
                dcc_download(id = "cc-download")
            end,
            section("Markdown", features = ["dcc_markdown", "mathjax", "dangerously_allow_html", "highlight_config"]) do
                dcc_markdown(CC_MARKDOWN, id = "cc-markdown", mathjax = true, dangerously_allow_html = true,
                             link_target = "_self", highlight_config = Dict("theme" => "light"))
            end,
            section("Tabs", features = ["dcc_tabs", "dcc_tab", "callback content", "query string"]) do
                dcc_tabs(id = "cc-tabs", value = initial_tab, children = [
                    dcc_tab(label = "Inputs", value = "inputs"),
                    dcc_tab(label = "Upload", value = "upload"),
                    dcc_tab(label = "Markdown", value = "markdown"),
                    dcc_tab(label = "Disabled", value = "disabled", disabled = true),
                ]),
                html_div(id = "cc-tabs-content", className = "p-2 border border-top-0"),
                html_h6("Tabs with embedded children (vertical)", className = "mt-3"),
                dcc_tabs(id = "cc-tabs-embedded", value = "one", vertical = true, children = [
                    dcc_tab(label = "One", value = "one", children = html_p("Embedded content one", className = "p-2")),
                    dcc_tab(label = "Two", value = "two", children = html_p("Embedded content two", className = "p-2"),
                            selected_style = Dict("borderLeft" => "4px solid #0d6efd")),
                ])
            end,
            section("Loading", features = ["dcc_loading", "type", "fullscreen=false", "color"]) do
                dbc_button("Load for 1 second", id = "cc-loading-btn", n_clicks = 0, size = "sm", className = "mb-2"),
                dbc_row() do
                    [dbc_col(dcc_loading(html_div(t, id = "cc-loading-$t", className = "small text-center p-3"),
                                         type = t, color = "#0d6efd"), xs = 4, md = 2)
                     for t in CC_LOADING_TYPES]
                end
            end,
            section("ConfirmDialog", features = ["dcc_confirmdialog", "dcc_confirmdialogprovider", "submit_n_clicks"]) do
                dbc_button("Open confirm dialog", id = "cc-confirm-btn", n_clicks = 0, size = "sm", className = "me-2"),
                dcc_confirmdialog(id = "cc-confirm", message = "Are you sure? (dcc_confirmdialog)"),
                dcc_confirmdialogprovider(
                    html_button("Provider-wrapped button", className = "btn btn-outline-secondary btn-sm"),
                    id = "cc-confirm-provider", message = "Confirm through the provider?"),
                html_div(id = "cc-confirm-output", className = "mt-2 small")
            end,
            section("Clipboard", features = ["dcc_clipboard", "target_id", "content", "n_clicks"]) do
                html_div(className = "d-flex align-items-center gap-2") do
                    dcc_textarea(id = "cc-clipboard-source", value = "Copy me to the clipboard", style = Dict("width" => "80%")),
                    dcc_clipboard(target_id = "cc-clipboard-source", title = "copy", id = "cc-clipboard-target",
                                  style = Dict("fontSize" => 20))
                end,
                html_div(className = "d-flex align-items-center gap-2 mt-2") do
                    html_span("Content set by callback:"),
                    dcc_clipboard(id = "cc-clipboard-callback", content = "", style = Dict("fontSize" => 20))
                end
            end,
            section("Tooltip on a graph", features = ["dcc_tooltip", "hoverData", "bbox", "show"]) do
                dcc_graph(id = "cc-tooltip-graph", clear_on_unhover = true, style = Dict("height" => "280px"),
                          figure = Plot(scatter(x = CITIES.lon, y = CITIES.lat, mode = "markers", text = CITIES.city,
                                                hoverinfo = "none", marker_size = 14),
                                        fig_layout("Hover a point for a dcc_tooltip"))),
                dcc_tooltip(id = "cc-tooltip", direction = "right")
            end,
            section("Link, Location & Geolocation", features = ["dcc_link", "refresh", "dcc_geolocation", "dcc_logoutbutton"]) do
                html_div(className = "d-flex flex-column gap-1") do
                    dcc_link("dcc_link to /table (client-side navigation)", href = "/table", id = "cc-link-spa"),
                    dcc_link("dcc_link with refresh=true", href = "/table", refresh = true, id = "cc-link-refresh"),
                    dcc_link("dcc_link to an external page (target=_blank)", href = "https://dash.plotly.com",
                             target = "_blank", id = "cc-link-external")
                end,
                html_hr(),
                dbc_button("Request geolocation", id = "cc-geo-btn", n_clicks = 0, size = "sm", className = "me-2"),
                dcc_geolocation(id = "cc-geolocation", high_accuracy = false, update_now = false),
                html_div(id = "cc-geo-output", className = "small mt-2"),
                html_hr(),
                dcc_logoutbutton(id = "cc-logout", logout_url = "/", label = "dcc_logoutbutton (posts to /)",
                                 className = "btn btn-outline-danger btn-sm")
            end,
        )
    end
end

function core_components_callbacks!(app)
    callback!(app, Output("cc-dropdown-output", "children"),
              Input("cc-dropdown-single", "value"), Input("cc-dropdown-multi", "value"),
              Input("cc-dropdown-multi", "search_value")) do single, multi, search
        return pretty((single = single, multi = multi, search_value = search))
    end
    callback!(app, Output("cc-slider-output", "children"), Input("cc-slider", "value"),
              Input("cc-rangeslider", "value"), Input("cc-slider-vertical", "value")) do s, r, v
        return pretty((slider = s, rangeslider = r, vertical = v))
    end
    input_types = CC_INPUT_TYPES
    callback!(app, Output("cc-input-output", "children"),
              [Input("cc-input-$t", "value") for t in input_types],
              [State("cc-input-text", "n_submit")]) do args...
        values = Dict(zip(input_types, args[1:end-1]))
        values["text.n_submit"] = args[end]
        return pretty(values)
    end
    callback!(app, Output("cc-textarea-output", "children"), Input("cc-textarea", "value"),
              Input("cc-textarea", "n_blur")) do value, n_blur
        return pretty((lines = length(split(something(value, ""), '\n')), chars = length(something(value, "")),
                       n_blur = n_blur))
    end
    callback!(app, Output("cc-check-output", "children"), Input("cc-checklist", "value"),
              Input("cc-radioitems", "value")) do check, radio
        return pretty((checklist = check, radioitems = radio))
    end
    callback!(app, Output("cc-date-output", "children"), Input("cc-date-single", "date"),
              Input("cc-date-range", "start_date"), Input("cc-date-range", "end_date")) do d, s, e
        nights = (isnothing(s) || isnothing(e)) ? nothing : (Date(e[1:10]) - Date(s[1:10])).value
        return pretty((single = d, start_date = s, end_date = e, nights = nights))
    end
    callback!(app, Output("cc-upload-output", "children"), Input("cc-upload", "contents"),
              State("cc-upload", "filename"), State("cc-upload", "last_modified"); prevent_initial_call = true) do contents, names, modified
        isnothing(contents) && throw(PreventUpdate())
        rows = map(zip(contents, names, modified)) do (c, n, m)
            header, b64 = split(c, ","; limit = 2)
            nbytes = length(Base64.base64decode(b64))
            preview = occursin("image/", header) ? html_img(src = c, style = Dict("maxHeight" => "60px")) :
                      occursin("text/", header) ? html_code(first(String(Base64.base64decode(b64)), 80)) : "—"
            html_tr([html_td(n), html_td(header), html_td(string(nbytes)),
                     html_td(string(unix2datetime(m / 1000))), html_td(preview)])
        end
        return dbc_table([html_thead(html_tr([html_th(h) for h in ["file", "type", "bytes", "modified", "preview"]])),
                          html_tbody(rows)], size = "sm", bordered = true, id = "cc-upload-table")
    end
    callback!(app, Output("cc-download", "data"),
              Input("cc-dl-text", "n_clicks"), Input("cc-dl-csv", "n_clicks"),
              Input("cc-dl-bytes", "n_clicks"), Input("cc-dl-file", "n_clicks"); prevent_initial_call = true) do _...
        trig = callback_context().triggered[1].prop_id
        if startswith(trig, "cc-dl-text")
            return dcc_send_string("Hello from Dash.jl at $(now())\n", "hello.txt")
        elseif startswith(trig, "cc-dl-csv")
            return dcc_send_string(sales_df(), "sales.csv") do io, df
                println(io, join(names(df), ","))
                for row in eachrow(df)
                    println(io, join(string.(values(row)), ","))
                end
            end
        elseif startswith(trig, "cc-dl-bytes")
            return dcc_send_bytes(UInt8.(0:255), "bytes.bin"; type = "application/octet-stream")
        else
            return dcc_send_file(joinpath(ASSETS_DIR, "logo.svg"), "dashapp-logo.svg"; type = "image/svg+xml")
        end
    end
    callback!(app, Output("cc-tabs-content", "children"), Input("cc-tabs", "value")) do tab
        return cc_tab_content(tab)
    end
    loading_types = CC_LOADING_TYPES
    callback!(app, [Output("cc-loading-$t", "children") for t in loading_types], Input("cc-loading-btn", "n_clicks");
              prevent_initial_call = true) do n
        sleep(1)
        return ["$t ✓ ($n)" for t in loading_types]
    end
    callback!(app, Output("cc-confirm", "displayed"), Input("cc-confirm-btn", "n_clicks");
              prevent_initial_call = true) do _
        return true
    end
    callback!(app, Output("cc-confirm-output", "children"),
              Input("cc-confirm", "submit_n_clicks"), Input("cc-confirm", "cancel_n_clicks"),
              Input("cc-confirm-provider", "submit_n_clicks"); prevent_initial_call = true) do ok, cancel, provider
        return "dialog OK: $(something(ok, 0)), dialog cancel: $(something(cancel, 0)), provider OK: $(something(provider, 0))"
    end
    callback!(app, Output("cc-clipboard-callback", "content"), Input("cc-clipboard-callback", "n_clicks");
              prevent_initial_call = true) do n
        return "Clipboard content generated by a Julia callback (click #$n) at $(now())"
    end
    callback!(app, Output("cc-tooltip", "show"), Output("cc-tooltip", "bbox"), Output("cc-tooltip", "children"),
              Input("cc-tooltip-graph", "hoverData")) do hover
        isnothing(hover) && return false, no_update(), no_update()
        pt = hover[:points][1]
        idx = pt[:pointNumber] + 1
        content = html_div([html_strong(CITIES.city[idx]), html_br(), "population: $(CITIES.pop_m[idx]) M"],
                           style = Dict("width" => "160px"))
        return true, pt[:bbox], content
    end
    callback!(app, Output("cc-geolocation", "update_now"), Input("cc-geo-btn", "n_clicks");
              prevent_initial_call = true) do _
        return true
    end
    callback!(app, Output("cc-geo-output", "children"), Input("cc-geolocation", "local_date"),
              Input("cc-geolocation", "position"), Input("cc-geolocation", "position_error")) do date, pos, err
        !isnothing(err) && return "Geolocation error: $(pretty(err))"
        isnothing(pos) && return "No position yet."
        return "lat $(pos[:lat]), lon $(pos[:lon]) at $date"
    end
    return nothing
end

register_page!(Page(
    path = "/core", name = "Core components", icon = "bi-ui-checks", group = "Dash",
    description = "Dropdown, sliders, inputs, date pickers, upload/download, markdown, tabs, loading, dialogs, clipboard, tooltip.",
    layout = core_components_layout, register_callbacks! = core_components_callbacks!,
))
