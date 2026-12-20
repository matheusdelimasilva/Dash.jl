# /html — Dash HTML Components (html_*): elements, attributes, styles and events.

function html_components_layout(query)
    return html_div() do
        page_header("HTML components", "A sweep of html_* elements, attributes (data-*, aria-*), inline styles and events.";
                    icon = "bi-code-slash"),
        grid2(
            section("Headings and text", features = ["h1–h6", "inline elements", "abbr title"]) do
                html_h1("h1 heading"), html_h2("h2 heading"), html_h3("h3 heading"),
                html_h4("h4 heading"), html_h5("h5 heading"), html_h6("h6 heading"),
                html_p([
                    "Text with ", html_b("b"), ", ", html_strong("strong"), ", ", html_i("i"), ", ", html_em("em"), ", ",
                    html_u("u"), ", ", html_s("s"), ", ", html_del("del"), ", ", html_ins("ins"), ", ",
                    html_mark("mark"), ", ", html_small("small"), ", x", html_sub("sub"), ", x", html_sup("sup"), ", ",
                    html_code("code"), ", ", html_kbd("Ctrl+C"), ", ", html_samp("samp"), ", ", html_var("var"), ", ",
                    html_abbr("HTML", title = "HyperText Markup Language"), ", ", html_q("q quote"), ", ",
                    html_cite("cite"), ", ", html_dfn("dfn"), ", ", html_time("time", dateTime = "2024-01-01"), ", ",
                    html_bdi("bdi"), " and ", html_data("data", value = "42"), ".",
                ], id = "ht-inline")
            end,
            section("Block elements", features = ["blockquote", "pre", "hr", "br", "address", "figure"]) do
                html_blockquote([html_p("A block quote."), html_footer(html_cite("Someone famous"))],
                                className = "blockquote border-start ps-3"),
                html_pre("pre-formatted\n    text keeps   spaces", className = "bg-light p-2"),
                html_hr(),
                html_address(["Address line 1", html_br(), "Address line 2"]),
                html_figure([html_img(src = "/assets/logo.png", alt = "DashApp logo (PNG)", height = 60, id = "ht-img"),
                             html_img(src = "/assets/logo.svg", alt = "DashApp logo (SVG)", height = 60, id = "ht-img-svg",
                                      className = "ms-2"),
                             html_figcaption("figure + figcaption + PNG and SVG from /assets. The SVG only shows if " *
                                             "the server sends Content-Type image/svg+xml.", className = "small text-muted")])
            end,
            section("Lists", features = ["ul", "ol (start, reversed)", "nested", "dl/dt/dd"]) do
                html_ul([html_li("Unordered"), html_li(["Nested", html_ul([html_li("child 1"), html_li("child 2")])])]),
                html_ol([html_li("Ordered from 5"), html_li("next"), html_li("next")], start = "5"),
                html_ol([html_li("Reversed"), html_li("list")], reversed = true),
                html_dl([html_dt("Term"), html_dd("Definition"), html_dt("Another"), html_dd("Another definition")])
            end,
            section("Table", features = ["table", "thead/tbody/tfoot", "colSpan", "rowSpan", "caption", "colgroup"]) do
                html_table(className = "table table-sm table-bordered") do
                    html_caption("A native html_table"),
                    html_colgroup([html_col(span = "1", style = Dict("backgroundColor" => "#f8f9fa")), html_col(span = "2")]),
                    html_thead(html_tr([html_th("Name"), html_th("Group", colSpan = 2)])),
                    html_tbody([
                        html_tr([html_td("a", rowSpan = 2), html_td("1"), html_td("2")]),
                        html_tr([html_td("3"), html_td("4")]),
                    ]),
                    html_tfoot(html_tr([html_td("Total"), html_td("10", colSpan = 2)]))
                end
            end,
            section("Interactive elements and events", features = ["n_clicks on any element", "n_clicks_timestamp",
                                                                   "details/summary", "button disabled"]) do
                html_button("html_button", id = "ht-button", n_clicks = 0, className = "btn btn-primary btn-sm me-2"),
                html_button("disabled", disabled = true, className = "btn btn-secondary btn-sm me-2"),
                html_span("clickable span", id = "ht-span", n_clicks = 0, className = "badge bg-info me-2",
                          style = Dict("cursor" => "pointer")),
                html_div("clickable div", id = "ht-div", n_clicks = 0, className = "border rounded p-2 mt-2",
                         style = Dict("cursor" => "pointer")),
                output_pre("ht-clicks-output"),
                html_details([html_summary("html_details / html_summary (click to expand)"),
                              html_p("Hidden content revealed.")], id = "ht-details", open = false)
            end,
            section("Attributes and styles", features = ["style dict (camelCase)", "data-*", "aria-*", "title",
                                                         "hidden", "tabIndex", "accessKey", "draggable", "lang", "dir"]) do
                html_div("Styled with an inline style dictionary", id = "ht-styled", style = Dict(
                    "backgroundColor" => "#0d6efd", "color" => "white", "padding" => "8px 12px",
                    "borderRadius" => "8px", "fontWeight" => 600, "boxShadow" => "0 2px 6px rgba(0,0,0,.2)",
                    "transition" => "all .3s")),
                html_div("data-* and aria-* attributes"; id = "ht-data-attrs", className = "mt-2",
                         Symbol("data-testid") => "ht-data-attrs", Symbol("data-value") => "42",
                         Symbol("aria-label") => "an aria label", role = "note"),
                html_div("hidden=true (you cannot see me)", hidden = true, id = "ht-hidden"),
                html_div("title tooltip, tabIndex=0, accessKey=k, draggable", title = "native title tooltip",
                         tabIndex = "0", accessKey = "k", draggable = "true", className = "mt-2 border p-1", id = "ht-misc"),
                html_p("مرحبا (dir=rtl, lang=ar)", dir = "rtl", lang = "ar", className = "mt-2")
            end,
            section("Native form elements", features = ["form", "fieldset/legend", "label", "select/option", "optgroup",
                                                        "datalist", "progress", "meter", "output"]) do
                html_form(id = "ht-form") do
                    html_fieldset() do
                        html_legend("fieldset + legend", className = "fs-6"),
                        html_label("Native select ", htmlFor = "ht-native-select"),
                        html_select(id = "ht-native-select", className = "form-select form-select-sm mb-2", children = [
                            html_optgroup(label = "Group A", children = [html_option("A1", value = "a1"),
                                                                         html_option("A2", value = "a2")]),
                            html_option("B", value = "b"),
                        ]),
                        html_label("Input with datalist ", htmlFor = "ht-datalist-input"),
                        dcc_input(id = "ht-datalist-input", list = "ht-datalist", className = "form-control form-control-sm"),
                        html_datalist(id = "ht-datalist", children = [html_option(value = v) for v in ["Julia", "Python", "R"]])
                    end
                end,
                html_div(className = "mt-2") do
                    html_label("progress "), html_progress(value = "70", max = "100"), html_br(),
                    html_label("meter "), html_meter(value = "0.6", min = "0", max = "1", low = "0.3", high = "0.8"),
                    html_br(), html_output("html_output", htmlFor = "ht-native-select")
                end
            end,
            section("Embedded content", features = ["iframe srcDoc", "img data URI", "svg asset", "a target=_blank",
                                                    "audio", "video", "canvas"]) do
                html_iframe(srcDoc = "<p style='font-family:sans-serif'>iframe <b>srcDoc</b> content</p>",
                            style = Dict("width" => "100%", "height" => "70px", "border" => "1px solid #dee2e6"),
                            id = "ht-iframe"),
                html_img(src = "data:image/svg+xml;utf8,<svg xmlns='http://www.w3.org/2000/svg' width='40' height='40'>" *
                               "<circle cx='20' cy='20' r='18' fill='%23198754'/></svg>",
                         alt = "data URI image", id = "ht-data-uri"),
                html_a(" html_a with target=_blank", href = "https://julialang.org", target = "_blank", rel = "noopener"),
                html_br(),
                html_audio(controls = true, id = "ht-audio", style = Dict("height" => "32px")),
                html_video(controls = true, width = "160", height = "90", id = "ht-video"),
                html_canvas(id = "ht-canvas", width = "120", height = "40", style = Dict("border" => "1px dashed gray"))
            end,
            section("Semantic layout", features = ["header", "nav", "main", "section", "article", "aside", "footer"]) do
                html_header("header", className = "border p-1 small"),
                html_nav("nav", className = "border p-1 small"),
                html_main(className = "border p-1 small") do
                    html_section([html_article("article", className = "border p-1"),
                                  html_aside("aside", className = "border p-1")], className = "d-flex gap-2")
                end,
                html_footer("footer", className = "border p-1 small")
            end,
        )
    end
end

function html_components_callbacks!(app)
    callback!(app, Output("ht-clicks-output", "children"),
              Input("ht-button", "n_clicks"), Input("ht-span", "n_clicks"), Input("ht-div", "n_clicks"),
              State("ht-button", "n_clicks_timestamp")) do b, s, d, ts
        return pretty((button = b, span = s, div = d, button_last_click_ms = ts))
    end
    return nothing
end

register_page!(Page(
    path = "/html", name = "HTML components", icon = "bi-code-slash", group = "Dash",
    description = "Headings, inline/block text, lists, tables, events, data-*/aria-* attributes, forms, media.",
    layout = html_components_layout, register_callbacks! = html_components_callbacks!,
))
