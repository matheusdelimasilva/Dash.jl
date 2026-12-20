# /bootstrap — Dash Bootstrap Components: layout, content, overlays, navigation and forms.

const BS_COLORS = ["primary", "secondary", "success", "danger", "warning", "info", "light", "dark"]

function bs_layout_section()
    box(text) = html_div(text, className = "bs-demo-box")
    return section("Layout: Container, Row, Col, Stack",
                   features = ["dbc_row", "dbc_col widths", "offset/order", "justify/align", "dbc_stack", "g-* gutters"]) do
        dbc_row([dbc_col(box("xs=12 md=4"), xs = 12, md = 4), dbc_col(box("xs=6 md=4"), xs = 6, md = 4),
                 dbc_col(box("xs=6 md=4"), xs = 6, md = 4)], className = "g-2 mb-2"),
        dbc_row([dbc_col(box("width=3 offset=1"), width = Dict("size" => 3, "offset" => 1)),
                 dbc_col(box("order=first"), width = Dict("size" => 3, "order" => "first")),
                 dbc_col(box("auto"), width = "auto")], className = "g-2 mb-2"),
        dbc_row([dbc_col(box("justify=center"), width = 3), dbc_col(box("align"), width = 3, align = "end")],
                justify = "center", className = "g-2 mb-2", style = Dict("minHeight" => "60px")),
        dbc_stack([box("Stack h 1"), box("Stack h 2"), html_div(box("ms-auto"), className = "ms-auto")],
                  direction = "horizontal", gap = 2, className = "mb-2"),
        dbc_stack([box("Stack v 1"), box("Stack v 2")], gap = 1)
    end
end

function bs_buttons_section()
    return section("Buttons, badges, groups", features = ["dbc_button colors", "outline", "size", "href", "dbc_badge pill",
                                                         "dbc_buttongroup vertical"]) do
        html_div([dbc_button(c, color = c, className = "me-1 mb-1", size = "sm", id = "bs-btn-$c", n_clicks = 0)
                  for c in BS_COLORS]),
        html_div([dbc_button(c, color = c, outline = true, className = "me-1 mb-1", size = "sm") for c in BS_COLORS[1:4]]),
        html_div(className = "mb-2") do
            dbc_button("Large", size = "lg", className = "me-1"),
            dbc_button("Disabled", disabled = true, className = "me-1"),
            dbc_button("Link (href)", href = "/callbacks", color = "link", className = "me-1"),
            dbc_button([html_i(className = "bi bi-download me-1"), "Icon"], color = "dark", className = "me-1"),
            dbc_button([html_i(className = "fa-solid fa-rocket me-1"), "Font Awesome"], color = "info")
        end,
        html_div(className = "mb-2") do
            [dbc_badge(c, color = c, className = "me-1", pill = i % 2 == 0, text_color = c == "light" ? "dark" : nothing)
             for (i, c) in enumerate(BS_COLORS)]
        end,
        dbc_button(["Notifications ", dbc_badge("4", color = "light", text_color = "primary", className = "ms-1")],
                   color = "primary", className = "me-2"),
        dbc_buttongroup([dbc_button("Left"), dbc_button("Middle"), dbc_button("Right")], size = "sm", className = "me-2"),
        dbc_buttongroup([dbc_button("Top", color = "secondary"), dbc_button("Bottom", color = "secondary")],
                        vertical = true, size = "sm"),
        html_div(["Clicks on colored buttons: ", html_code("0", id = "bs-btn-total")], className = "small mt-2")
    end
end

function bs_cards_section()
    img = "/assets/logo.png"
    return section("Cards", features = ["dbc_card", "cardheader/footer", "cardimg", "cardimgoverlay", "cardlink", "cardgroup"]) do
        dbc_cardgroup(className = "mb-2") do
            dbc_card([dbc_cardimg(src = img, top = true, style = Dict("height" => "90px", "objectFit" => "contain")),
                      dbc_cardbody([html_h6("Image on top", className = "card-title"),
                                    html_p("Card text in a card group.", className = "card-text small"),
                                    dbc_cardlink("Card link", href = "/table")])]),
            dbc_card([dbc_cardheader("Header"),
                      dbc_cardbody(html_p("Card with header and footer.", className = "small mb-0")),
                      dbc_cardfooter("Footer")], color = "primary", outline = true),
            dbc_card([dbc_cardimg(src = img, style = Dict("height" => "140px", "objectFit" => "cover", "opacity" => "0.25")),
                      dbc_cardimgoverlay(dbc_cardbody([html_h6("Image overlay"), html_small("Text over the image")]))]),
            dbc_card(dbc_cardbody([html_h6("Inverse", className = "text-white"), html_small("color=dark inverse=true")]),
                     color = "dark", inverse = true)
        end
    end
end

function bs_feedback_section()
    return section("Alerts, progress, spinners, placeholders",
                   features = ["dbc_alert dismissable", "duration", "dbc_progress stacked/striped/animated",
                               "dbc_spinner", "dbc_placeholder"]) do
        dbc_alert("A dismissable success alert.", color = "success", dismissable = true, id = "bs-alert-dismiss",
                  is_open = true, className = "py-2"),
        dbc_alert([html_i(className = "bi bi-info-circle me-2"), "Alert with an icon and a ",
                   html_a("link", href = "/html", className = "alert-link"), "."], color = "info", className = "py-2"),
        dbc_button("Show auto-dismissing alert (3 s)", id = "bs-alert-btn", n_clicks = 0, size = "sm", className = "mb-2"),
        dbc_alert("I disappear after 3 seconds (duration=3000).", id = "bs-alert-auto", is_open = false,
                  duration = 3000, color = "warning", className = "py-2"),
        dbc_progress(id = "bs-progress", value = 0, label = "0%", striped = true, animated = true, className = "mb-2"),
        dcc_interval(id = "bs-progress-interval", interval = 400, max_intervals = 25),
        dbc_progress([dbc_progress(value = 20, color = "success", bar = true, label = "20%"),
                      dbc_progress(value = 30, color = "warning", bar = true, label = "30%"),
                      dbc_progress(value = 15, color = "danger", bar = true)], className = "mb-2"),
        html_div(className = "d-flex align-items-center gap-2 mb-2") do
            [dbc_spinner(color = c, size = "sm") for c in BS_COLORS[1:4]]...,
            [dbc_spinner(color = c, type = "grow", size = "sm") for c in BS_COLORS[5:8]]...
        end,
        html_div([dbc_placeholder(xs = 6), html_br(), dbc_placeholder(xs = 4, animation = "glow"), html_br(),
                  dbc_placeholder(xs = 8, animation = "wave", color = "primary")], className = "mb-2"),
        dbc_button("Run a slow callback inside dbc_spinner", id = "bs-spinner-btn", n_clicks = 0, size = "sm"),
        dbc_spinner(html_div("Idle", id = "bs-spinner-output", className = "p-2"), color = "primary",
                    spinner_style = Dict("width" => "2rem", "height" => "2rem"))
    end
end

function bs_overlays_section()
    return section("Overlays: Modal, Offcanvas, Toast, Tooltip, Popover",
                   features = ["dbc_modal", "dbc_offcanvas", "dbc_toast", "dbc_tooltip", "dbc_popover", "is_open"]) do
        html_div(className = "d-flex flex-wrap gap-2 mb-2") do
            dbc_button("Open modal", id = "bs-modal-open", n_clicks = 0),
            dbc_button("Open offcanvas", id = "bs-offcanvas-open", n_clicks = 0, color = "secondary"),
            dbc_button("Show toast", id = "bs-toast-open", n_clicks = 0, color = "success"),
            dbc_button("Hover for tooltip", id = "bs-tooltip-target", color = "info", outline = true),
            dbc_button("Click for popover", id = "bs-popover-target", color = "warning", outline = true)
        end,
        dbc_modal(id = "bs-modal", is_open = false, centered = true, scrollable = true, size = "lg",
                  backdrop = "static") do
            dbc_modalheader(dbc_modaltitle("A static-backdrop modal"), close_button = true),
            dbc_modalbody([html_p("Long content to make it scroll. " ^ 20), dbc_input(placeholder = "Inputs work too",
                                                                                      id = "bs-modal-input")]),
            dbc_modalfooter(dbc_button("Close", id = "bs-modal-close", n_clicks = 0, className = "ms-auto"))
        end,
        dbc_offcanvas(id = "bs-offcanvas", title = "Offcanvas", is_open = false, placement = "end", scrollable = true,
                      children = [html_p("Placement end, scrollable body."),
                                  dbc_listgroup([dbc_listgroupitem("Item $i", action = true) for i in 1:4])]),
        dbc_toast(id = "bs-toast", header = "Toast header", icon = "success", is_open = false, dismissable = true,
                  duration = 4000, style = Dict("position" => "fixed", "top" => 70, "right" => 10, "width" => 300,
                                                "zIndex" => 1080),
                  children = html_p("I'm a toast. I close after 4 seconds.", className = "mb-0")),
        dbc_tooltip("Tooltip text (placement=top)", target = "bs-tooltip-target", placement = "top"),
        dbc_popover([dbc_popoverheader("Popover header"), dbc_popoverbody("Popover body, trigger=legacy")],
                    target = "bs-popover-target", trigger = "legacy", placement = "bottom"),
        html_small(["Modal opened: ", html_code("0", id = "bs-modal-count"), " times"])
    end
end

function bs_disclosure_section()
    return section("Accordion, Collapse, Fade, Tabs", features = ["dbc_accordion", "active_item", "always_open",
                                                                  "dbc_collapse", "dbc_fade", "dbc_tabs", "active_tab"]) do
        dbc_accordion(id = "bs-accordion", active_item = "item-1", always_open = false, className = "mb-2") do
            dbc_accordionitem("First item content.", title = "Item 1", item_id = "item-1"),
            dbc_accordionitem("Second item content.", title = "Item 2", item_id = "item-2"),
            dbc_accordionitem(dcc_markdown("Third item with **markdown**."), title = "Item 3", item_id = "item-3")
        end,
        html_small(["Active accordion item: ", html_code("", id = "bs-accordion-active")]),
        html_div(className = "d-flex gap-2 my-2") do
            dbc_button("Toggle collapse", id = "bs-collapse-btn", n_clicks = 0, size = "sm"),
            dbc_button("Toggle fade", id = "bs-fade-btn", n_clicks = 0, size = "sm", color = "secondary")
        end,
        dbc_collapse(dbc_card(dbc_cardbody("Collapsed content")), id = "bs-collapse", is_open = false),
        dbc_fade(dbc_card(dbc_cardbody("Fading content")), id = "bs-fade", is_in = true, appear = false),
        dbc_tabs(id = "bs-tabs", active_tab = "tab-a", className = "mt-2") do
            dbc_tab(label = "Tab A", tab_id = "tab-a"),
            dbc_tab(label = "Tab B", tab_id = "tab-b", label_style = Dict("color" => "#198754")),
            dbc_tab(label = "Disabled", tab_id = "tab-c", disabled = true)
        end,
        html_div(id = "bs-tabs-content", className = "border border-top-0 p-2")
    end
end

function bs_navigation_section()
    return section("Navigation", features = ["dbc_navbarsimple", "dbc_dropdownmenu", "dbc_nav", "dbc_pagination",
                                             "dbc_breadcrumb", "dbc_listgroup", "dbc_carousel"]) do
        dbc_navbarsimple(brand = "NavbarSimple", brand_href = "/bootstrap", color = "primary", dark = true,
                         className = "mb-2", fluid = true) do
            dbc_navitem(dbc_navlink("Home", href = "/")),
            dbc_dropdownmenu(label = "More", nav = true, in_navbar = true, align_end = true, children = [
                dbc_dropdownmenuitem("Header", header = true),
                dbc_dropdownmenuitem("Callbacks", href = "/callbacks"),
                dbc_dropdownmenuitem(divider = true),
                dbc_dropdownmenuitem("Table", href = "/table"),
            ])
        end,
        html_div(className = "d-flex flex-wrap gap-2 align-items-center mb-2") do
            dbc_dropdownmenu(label = "Dropdown (n_clicks)", id = "bs-dropdown", color = "secondary", size = "sm",
                             children = [dbc_dropdownmenuitem("Action $i", id = "bs-dd-item-$i", n_clicks = 0) for i in 1:3]),
            dbc_dropdownmenu(label = "dropup", direction = "up", size = "sm", color = "light",
                             children = [dbc_dropdownmenuitem("Up item")]),
            html_small(["Dropdown picked: ", html_code("none", id = "bs-dropdown-output")])
        end,
        dbc_nav([dbc_navlink("Active", active = true, href = "#"), dbc_navlink("Link", href = "#"),
                 dbc_navlink("Disabled", disabled = true, href = "#")], pills = true, className = "mb-2"),
        dbc_pagination(id = "bs-pagination", max_value = 10, active_page = 1, fully_expanded = false,
                       first_last = true, previous_next = true, size = "sm"),
        html_small(["Page: ", html_code("1", id = "bs-pagination-output")]),
        dbc_breadcrumb(items = [Dict("label" => "Home", "href" => "/", "external_link" => false),
                                Dict("label" => "Bootstrap", "href" => "/bootstrap"),
                                Dict("label" => "Breadcrumb", "active" => true)], className = "mt-2"),
        dbc_listgroup(className = "mb-2", horizontal = true) do
            dbc_listgroupitem("Active", active = true),
            dbc_listgroupitem("Action (n_clicks)", id = "bs-listgroup-action", action = true, n_clicks = 0),
            dbc_listgroupitem("Success", color = "success"),
            dbc_listgroupitem("Disabled", disabled = true)
        end,
        dbc_carousel(id = "bs-carousel", controls = true, indicators = true, interval = 3000, ride = "carousel",
                     variant = "dark", className = "bs-carousel",
                     items = [Dict("key" => string(i), "src" => "/assets/slide$(i).png", "header" => "Slide $i",
                                   "caption" => "Carousel caption $i") for i in 1:3]),
        html_small(["Carousel active_index: ", html_code("0", id = "bs-carousel-index")])
    end
end

function bs_table_section()
    df = first(sales_df(), 6)
    return section("Table", features = ["dbc_table", "striped", "bordered", "hover", "responsive", "color"]) do
        dbc_checklist(id = "bs-table-options", switch = true, inline = true, value = ["striped", "hover"],
                      options = [(label = o, value = o) for o in ["striped", "bordered", "hover", "borderless", "dark"]]),
        html_div(id = "bs-table-wrapper") do
            bs_table(df, ["striped", "hover"])
        end
    end
end

function bs_table(df, opts)
    return dbc_table([
        html_thead(html_tr([html_th(c) for c in names(df)])),
        html_tbody([html_tr([html_td(string(v)) for v in row]) for row in eachrow(df)]),
    ], striped = "striped" in opts, bordered = "bordered" in opts, hover = "hover" in opts,
       borderless = "borderless" in opts, color = "dark" in opts ? "dark" : nothing, responsive = true,
       size = "sm", id = "bs-table")
end

function bs_form_section()
    return section("Forms", features = ["dbc_form", "dbc_input valid/invalid", "dbc_formfeedback", "dbc_formfloating",
                                        "dbc_inputgroup", "dbc_select", "dbc_checklist switch", "dbc_radioitems",
                                        "dbc_checkbox", "dbc_switch", "dbc_textarea", "n_submit"]) do
        dbc_form(id = "bs-form", prevent_default_on_submit = true) do
            dbc_row(className = "g-3") do
                dbc_col(md = 6) do
                    dbc_label("Email", html_for = "bs-email"),
                    dbc_input(id = "bs-email", type = "email", placeholder = "you@example.com", value = ""),
                    dbc_formfeedback("Looks good!", type = "valid"),
                    dbc_formfeedback("Please enter a valid email.", type = "invalid"),
                    dbc_formtext("Validated by a callback (valid / invalid props).")
                end,
                dbc_col(md = 6) do
                    dbc_formfloating() do
                        dbc_input(id = "bs-floating", type = "text", placeholder = "Floating label"),
                        dbc_label("Floating label", html_for = "bs-floating")
                    end
                end,
                dbc_col(md = 6) do
                    dbc_inputgroup() do
                        dbc_inputgrouptext("\$"),
                        dbc_input(id = "bs-amount", type = "number", placeholder = "Amount", min = 0, step = 0.01),
                        dbc_inputgrouptext(".00")
                    end
                end,
                dbc_col(md = 6) do
                    dbc_select(id = "bs-select", value = "2", options = [
                        Dict("label" => "Option 1", "value" => "1"),
                        Dict("label" => "Option 2", "value" => "2"),
                        Dict("label" => "Disabled option", "value" => "3", "disabled" => true),
                    ])
                end,
                dbc_col(md = 4) do
                    dbc_label("Checklist (switch)"),
                    dbc_checklist(id = "bs-checklist", switch = true, value = [1],
                                  options = [(label = "Alpha", value = 1), (label = "Beta", value = 2),
                                             Dict("label" => "Disabled", "value" => 3, "disabled" => true)])
                end,
                dbc_col(md = 4) do
                    dbc_label("Radio items (button style)"),
                    html_div(className = "radio-group") do
                        dbc_radioitems(id = "bs-radio", className = "btn-group", inputClassName = "btn-check",
                                       labelClassName = "btn btn-outline-primary btn-sm",
                                       labelCheckedClassName = "active", value = "b",
                                       options = [(label = "A", value = "a"), (label = "B", value = "b"),
                                                  (label = "C", value = "c")])
                    end
                end,
                dbc_col(md = 4) do
                    dbc_checkbox(id = "bs-checkbox", label = "Standalone checkbox", value = false),
                    dbc_radiobutton(id = "bs-radiobutton", label = "Standalone radio button", value = false),
                    dbc_switch(id = "bs-switch", label = "Standalone switch", value = true)
                end,
                dbc_col(md = 12) do
                    dbc_textarea(id = "bs-textarea", placeholder = "Textarea", rows = 2)
                end,
                dbc_col(md = 12) do
                    dbc_button("Submit form", id = "bs-submit", type = "submit", color = "primary", n_clicks = 0)
                end
            end
        end,
        output_pre("bs-form-output")
    end
end

function bs_theme_section()
    return section("Themes and icons", features = ["dbc_themes", "dbc_icons", "persistence", "html_link"]) do
        html_p(["The theme selector in the navbar swaps the Bootswatch stylesheet through an ",
                html_code("html_link"), " and is persisted to localStorage (", html_code("persistence_type = \"local\""),
                "). ", length(THEME_OPTIONS), " themes are available in ", html_code("dbc_themes"), "."]),
        html_div(className = "d-flex flex-wrap gap-3 fs-4") do
            [html_i(className = "bi bi-$n", title = n) for n in ["alarm", "bag", "bell", "bug", "camera", "cloud-sun", "cpu"]]...,
            [html_i(className = "fa-solid fa-$n", title = n) for n in ["house", "user", "gear", "chart-line"]]...
        end
    end
end

function bootstrap_layout(query)
    return html_div() do
        page_header("Dash Bootstrap Components", "Every dbc_* component, with callbacks on their interactive props.";
                    icon = "bi-bootstrap"),
        bs_layout_section(),
        grid2(bs_buttons_section(), bs_cards_section(), bs_feedback_section(), bs_overlays_section(),
              bs_disclosure_section(), bs_navigation_section()),
        bs_table_section(),
        bs_form_section(),
        bs_theme_section()
    end
end

function bootstrap_callbacks!(app)
    callback!(app, Output("bs-btn-total", "children"), [Input("bs-btn-$c", "n_clicks") for c in BS_COLORS]) do clicks...
        return string(sum(something.(clicks, 0)))
    end
    callback!(app, Output("bs-alert-auto", "is_open"), Input("bs-alert-btn", "n_clicks"); prevent_initial_call = true) do _
        return true
    end
    callback!(app, Output("bs-progress", "value"), Output("bs-progress", "label"),
              Input("bs-progress-interval", "n_intervals")) do n
        v = min(100, 4 * something(n, 0))
        return v, "$v%"
    end
    callback!(app, Output("bs-spinner-output", "children"), Input("bs-spinner-btn", "n_clicks");
              prevent_initial_call = true) do n
        sleep(1.2)
        return "Finished slow callback #$n at $(Dates.format(now(), "HH:MM:SS"))"
    end
    callback!(app, Output("bs-modal", "is_open"), Output("bs-modal-count", "children"),
              Input("bs-modal-open", "n_clicks"), Input("bs-modal-close", "n_clicks"),
              State("bs-modal", "is_open"); prevent_initial_call = true) do open_n, close_n, is_open
        trig = callback_context().triggered[1].prop_id
        return trig == "bs-modal-open.n_clicks" ? (true, string(open_n)) : (false, no_update())
    end
    callback!(app, Output("bs-offcanvas", "is_open"), Input("bs-offcanvas-open", "n_clicks"),
              State("bs-offcanvas", "is_open"); prevent_initial_call = true) do _, is_open
        return !is_open
    end
    callback!(app, Output("bs-toast", "is_open"), Input("bs-toast-open", "n_clicks"); prevent_initial_call = true) do _
        return true
    end
    callback!(app, Output("bs-accordion-active", "children"), Input("bs-accordion", "active_item")) do item
        return string(something(item, "none"))
    end
    callback!(app, Output("bs-collapse", "is_open"), Input("bs-collapse-btn", "n_clicks"),
              State("bs-collapse", "is_open"); prevent_initial_call = true) do _, is_open
        return !is_open
    end
    callback!(app, Output("bs-fade", "is_in"), Input("bs-fade-btn", "n_clicks"),
              State("bs-fade", "is_in"); prevent_initial_call = true) do _, is_in
        return !is_in
    end
    callback!(app, Output("bs-tabs-content", "children"), Input("bs-tabs", "active_tab")) do tab
        return html_p("Content for $(tab), rendered by a callback.", className = "mb-0")
    end
    callback!(app, Output("bs-dropdown-output", "children"), [Input("bs-dd-item-$i", "n_clicks") for i in 1:3];
              prevent_initial_call = true) do clicks...
        return callback_context().triggered[1].prop_id
    end
    callback!(app, Output("bs-pagination-output", "children"), Input("bs-pagination", "active_page")) do page
        return string(page)
    end
    callback!(app, Output("bs-carousel-index", "children"), Input("bs-carousel", "active_index")) do i
        return string(something(i, 0))
    end
    callback!(app, Output("bs-table-wrapper", "children"), Input("bs-table-options", "value");
              prevent_initial_call = true) do opts
        return bs_table(first(sales_df(), 6), something(opts, String[]))
    end
    callback!(app, Output("bs-email", "valid"), Output("bs-email", "invalid"), Input("bs-email", "value")) do email
        (isnothing(email) || isempty(email)) && return false, false
        ok = occursin(r"^[^@\s]+@[^@\s]+\.[a-z]{2,}$"i, email)
        return ok, !ok
    end
    callback!(app, Output("bs-form-output", "children"),
              Input("bs-submit", "n_clicks"), Input("bs-form", "n_submit"),
              State("bs-email", "value"), State("bs-floating", "value"), State("bs-amount", "value"),
              State("bs-select", "value"), State("bs-checklist", "value"), State("bs-radio", "value"),
              State("bs-checkbox", "value"), State("bs-radiobutton", "value"), State("bs-switch", "value"),
              State("bs-textarea", "value"); prevent_initial_call = true) do clicks, n_submit, vals...
        keys = (:email, :floating, :amount, :select, :checklist, :radio, :checkbox, :radiobutton, :switch, :textarea)
        return pretty(merge((submit_clicks = clicks, form_n_submit = n_submit), NamedTuple{keys}(vals)))
    end
    return nothing
end

register_page!(Page(
    path = "/bootstrap", name = "Bootstrap components", icon = "bi-bootstrap", group = "Bootstrap",
    description = "Grid, buttons, cards, alerts, progress, modal, offcanvas, toast, popover, accordion, tabs, " *
                  "navbar, pagination, carousel, tables, forms and themes.",
    layout = bootstrap_layout, register_callbacks! = bootstrap_callbacks!,
))
