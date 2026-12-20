# /table — DashTable (dash_datatable): native and server-side features.

using Dash.TableFormat: Format, Scheme, Sign, DSymbol, Group, Trim

const DT_MONEY = Format(group = Group.yes, precision = 2, scheme = Scheme.fixed, symbol = DSymbol.yes)
const DT_PERCENT = Format(precision = 1, scheme = Scheme.percentage, sign = Sign.parantheses)
const DT_UNITS = Format(group = Group.yes, trim = Trim.yes)

function dt_columns()
    return [
        Dict("name" => "ID", "id" => "id", "type" => "numeric", "editable" => false),
        Dict("name" => "Region", "id" => "region", "presentation" => "dropdown"),
        Dict("name" => "Product", "id" => "product", "renamable" => true),
        Dict("name" => "Units", "id" => "units", "type" => "numeric", "format" => DT_UNITS,
             "on_change" => Dict("action" => "coerce", "failure" => "default"), "validation" => Dict("default" => 0)),
        Dict("name" => "Price", "id" => "price", "type" => "numeric", "format" => DT_MONEY),
        Dict("name" => "Revenue", "id" => "revenue", "type" => "numeric", "format" => DT_MONEY, "editable" => false),
        Dict("name" => "Growth", "id" => "growth", "type" => "numeric", "format" => DT_PERCENT),
        Dict("name" => "In stock", "id" => "in_stock_md", "presentation" => "markdown", "editable" => false),
        Dict("name" => "Launched", "id" => "launched", "type" => "datetime", "deletable" => true),
    ]
end

function dt_records()
    rows = df_to_records(sales_df())
    for r in rows
        r["in_stock_md"] = r["in_stock"] ? "✅ **yes**" : "❌ _no_"
        delete!(r, "in_stock")
    end
    return rows
end

const DT_CONDITIONAL = [
    Dict("if" => Dict("row_index" => "odd"), "backgroundColor" => "#f6f7f9"),
    Dict("if" => Dict("filter_query" => "{growth} < 0", "column_id" => "growth"),
         "color" => "#dc3545", "fontWeight" => "bold"),
    Dict("if" => Dict("filter_query" => "{units} > 400"), "backgroundColor" => "#d1e7dd"),
    Dict("if" => Dict("state" => "active"), "backgroundColor" => "#cfe2ff", "border" => "1px solid #0d6efd"),
    Dict("if" => Dict("column_id" => "revenue"), "textAlign" => "right", "fontFamily" => "monospace"),
]

"Compare a DashTable filter value with a cell value."
function dt_match(cell, op, value)
    num = tryparse(Float64, value)
    if op in ("contains", "icontains")
        return occursin(lowercase(value), lowercase(string(cell)))
    elseif op == "datestartswith"
        return startswith(string(cell), value)
    elseif !isnothing(num) && cell isa Number
        a = Float64(cell)
        return op == "=" ? a == num : op == "!=" ? a != num : op == "<" ? a < num :
               op == "<=" ? a <= num : op == ">" ? a > num : op == ">=" ? a >= num : true
    else
        s = string(cell)
        return op == "=" ? s == value : op == "!=" ? s != value : op == "<" ? s < value :
               op == "<=" ? s <= value : op == ">" ? s > value : op == ">=" ? s >= value : true
    end
end

"""
    dt_filter(rows, filter_query)

Apply a DashTable `filter_query` server side. Supports clauses joined by
`&&` with the operators the native filter UI writes:
`= != < <= > >= contains icontains datestartswith` (and the `s`/`i` prefixed forms).
"""
function dt_filter(rows, filter_query)
    (isnothing(filter_query) || isempty(strip(filter_query))) && return rows
    clauses = split(filter_query, " && ")
    ops = Dict("eq" => "=", "ne" => "!=", "lt" => "<", "le" => "<=", "gt" => ">", "ge" => ">=")
    out = rows
    for clause in clauses
        m = match(r"^\{(.+?)\}\s+([a-z]*[<>=!]+|[a-z]+)\s+(.+)$", strip(clause))
        isnothing(m) && continue
        col, op, raw = m.captures
        op = replace(op, r"^[si](?=[<>=!]|eq|ne|lt|le|gt|ge|contains)" => "")
        op = get(ops, op, op)
        value = strip(raw, ['"', '\'', ' '])
        out = filter(r -> dt_match(get(r, col, ""), op, value), out)
    end
    return out
end

function datatable_layout(query)
    return html_div() do
        page_header("DataTable", "dash_datatable with native features, server-side paging/sorting/filtering and " *
                    "Dash.jl's TableFormat helpers.";
                    icon = "bi-table"),
        section("Native features",
                features = ["sort multi", "filter native", "paging", "editable", "row_selectable", "row_deletable",
                            "dropdown cells", "markdown cells", "Format", "export csv", "tooltips",
                            "style_data_conditional", "fixed_rows"]) do
            dbc_button([html_i(className = "bi bi-plus-lg me-1"), "Add row"], id = "dt-add-row", n_clicks = 0,
                       size = "sm", className = "mb-2"),
            dash_datatable(
                id = "dt-native",
                columns = dt_columns(),
                data = dt_records(),
                editable = true,
                sort_action = "native", sort_mode = "multi",
                filter_action = "native",
                page_action = "native", page_size = 8, page_current = 0,
                row_selectable = "multi", selected_rows = [0],
                row_deletable = true,
                column_selectable = "single",
                export_format = "csv", export_headers = "display",
                fixed_rows = Dict("headers" => true),
                dropdown = Dict("region" => Dict("options" => [(label = r, value = r) for r in ["North", "South", "East", "West"]],
                                                 "clearable" => false)),
                tooltip_header = Dict("growth" => "Year over year growth", "price" => "Unit price in USD"),
                tooltip_data = [Dict("product" => Dict("value" => "**$(r["product"])** in $(r["region"])", "type" => "markdown"))
                                for r in dt_records()],
                tooltip_duration = nothing,
                markdown_options = Dict("html" => false, "link_target" => "_blank"),
                style_table = Dict("overflowX" => "auto", "maxHeight" => "420px"),
                style_cell = Dict("fontFamily" => "system-ui, sans-serif", "fontSize" => "0.85rem", "padding" => "4px 8px",
                                  "minWidth" => "80px"),
                style_header = Dict("fontWeight" => "bold", "backgroundColor" => "#f1f3f5"),
                style_data_conditional = DT_CONDITIONAL,
                css = [Dict("selector" => ".dash-spreadsheet td div", "rule" => "line-height: 1.2;")],
            ),
            dbc_row(className = "mt-3 g-3") do
                dbc_col(output_pre("dt-native-info"), md = 5),
                dbc_col(dcc_graph(id = "dt-native-graph", style = Dict("height" => "300px")), md = 7)
            end
        end,
        section("Server-side paging, sorting and filtering",
                description = "page_action, sort_action and filter_action are all \"custom\": every interaction " *
                              "is a callback and Julia returns only the visible page. Try filters like `> 200` on Units " *
                              "or `North` on Region.",
                features = ["page_action=custom", "sort_action=custom", "filter_action=custom", "page_count"]) do
            dash_datatable(
                id = "dt-backend",
                columns = [Dict("name" => n, "id" => n) for n in ["id", "region", "product", "units", "price", "growth"]],
                page_current = 0, page_size = 6, page_action = "custom",
                sort_action = "custom", sort_mode = "single", sort_by = [],
                filter_action = "custom", filter_query = "",
                style_table = Dict("overflowX" => "auto"),
            ),
            html_small(id = "dt-backend-info", className = "text-muted")
        end,
        grid2(
            section("Multi-level headers", features = ["merge_duplicate_headers", "name as vector", "hidden_columns"]) do
                dash_datatable(
                    id = "dt-headers",
                    columns = [
                        Dict("name" => ["Location", "Region"], "id" => "region"),
                        Dict("name" => ["Location", "Product"], "id" => "product"),
                        Dict("name" => ["Numbers", "Units"], "id" => "units"),
                        Dict("name" => ["Numbers", "Price"], "id" => "price", "type" => "numeric", "format" => DT_MONEY),
                        Dict("name" => ["Numbers", "Hidden"], "id" => "id"),
                    ],
                    data = first(dt_records(), 6),
                    merge_duplicate_headers = true,
                    hidden_columns = ["id"],
                    style_cell = Dict("textAlign" => "center"),
                )
            end,
            section("TableFormat helpers", features = ["Format", "Scheme", "Sign", "DSymbol", "money()", "percentage()"]) do
                dt_format_demo()
            end,
        )
    end
end

"Show Dash.TableFormat helpers, including a known bug in `money()`."
function dt_format_demo()
    rows = [Dict("v" => v) for v in [1234.5678, -0.0421, 0.5, 1e6]]
    money_status = try
        Dash.TableFormat.money(2)
        dbc_badge("TableFormat.money(2) works", color = "success", id = "dt-money-status")
    catch err
        dbc_badge("TableFormat.money(2) throws: " * first(sprint(showerror, err), 60), color = "warning",
                  id = "dt-money-status", className = "text-wrap")
    end
    return html_div([
        money_status,
        dash_datatable(
            id = "dt-formats",
            columns = [
                Dict("name" => "raw", "id" => "v", "type" => "numeric"),
                Dict("name" => "Format(money)", "id" => "v", "type" => "numeric", "format" => DT_MONEY),
                Dict("name" => "percentage(1)", "id" => "v", "type" => "numeric",
                     "format" => Dash.TableFormat.percentage(1)),
                Dict("name" => "SI prefix", "id" => "v", "type" => "numeric",
                     "format" => Format(precision = 3, scheme = Scheme.decimal_si_prefix)),
                Dict("name" => "exponent", "id" => "v", "type" => "numeric",
                     "format" => Format(precision = 2, scheme = Scheme.exponent)),
            ],
            data = rows,
            style_cell = Dict("textAlign" => "right", "fontFamily" => "monospace"),
        ),
    ], className = "d-flex flex-column gap-2")
end

function datatable_callbacks!(app)
    callback!(app, Output("dt-native", "data"), Input("dt-add-row", "n_clicks"),
              State("dt-native", "data"), State("dt-native", "columns"); prevent_initial_call = true) do n, data, cols
        rows = collect(Any, something(data, []))
        new_id = isempty(rows) ? 1 : maximum(r -> something(get(r, :id, 0), 0), rows) + 1
        row = Dict{String,Any}(String(c[:id]) => nothing for c in cols)
        row["id"] = new_id
        row["region"] = "North"
        row["product"] = "New product $n"
        row["units"] = 0
        push!(rows, row)
        return rows
    end

    callback!(app, Output("dt-native-info", "children"), Output("dt-native-graph", "figure"),
              Input("dt-native", "derived_virtual_data"), Input("dt-native", "derived_virtual_selected_rows"),
              Input("dt-native", "active_cell"), Input("dt-native", "selected_columns"),
              Input("dt-native", "data_timestamp")) do rows, selected, active, selcols, ts
        rows = something(rows, [])
        selected = something(selected, [])
        info = pretty((visible_rows = length(rows), selected_rows = selected, active_cell = active,
                       selected_columns = selcols, data_timestamp = ts))
        products = [string(get(r, :product, "")) for r in rows]
        revenue = [something(get(r, :revenue, 0), 0) for r in rows]
        colors = [(i - 1) in selected ? "#dc3545" : "#0d6efd" for i in eachindex(rows)]
        fig = Plot(bar(x = products, y = revenue, marker_color = colors),
                   fig_layout("Revenue of visible rows (selected in red)"; xaxis_tickangle = -30))
        return info, fig
    end

    callback!(app, Output("dt-backend", "data"), Output("dt-backend", "page_count"), Output("dt-backend-info", "children"),
              Input("dt-backend", "page_current"), Input("dt-backend", "page_size"),
              Input("dt-backend", "sort_by"), Input("dt-backend", "filter_query")) do page, size, sort_by, filter_query
        rows = df_to_records(select(sales_df(), [:id, :region, :product, :units, :price, :growth]))
        rows = dt_filter(rows, filter_query)
        if !isnothing(sort_by) && !isempty(sort_by)
            col = String(sort_by[1][:column_id])
            rev = sort_by[1][:direction] == "desc"
            rows = sort(rows; by = r -> r[col], rev = rev)
        end
        page = something(page, 0); size = something(size, 6)
        page_count = max(1, cld(length(rows), size))
        start = page * size + 1
        visible = start > length(rows) ? [] : rows[start:min(end, start + size - 1)]
        info = "Server returned rows $(start)–$(start + length(visible) - 1) of $(length(rows)) " *
               "(filter: \"$(something(filter_query, ""))\", sort: $(isnothing(sort_by) || isempty(sort_by) ? "none" : pretty(sort_by)))"
        return visible, page_count, info
    end
    return nothing
end

register_page!(Page(
    path = "/table", name = "DataTable", icon = "bi-table", group = "Dash",
    description = "Sorting, filtering, paging, editing, selection, conditional styles, server-side mode, Format.",
    layout = datatable_layout, register_callbacks! = datatable_callbacks!,
))
