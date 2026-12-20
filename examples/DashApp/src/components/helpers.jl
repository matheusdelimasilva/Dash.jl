# Small layout helpers shared by every page.

"Page title block shown at the top of each page."
function page_header(title, subtitle = nothing; icon = nothing)
    heading = isnothing(icon) ? title : [html_i(className = "bi $icon me-2"), title]
    return html_div(className = "page-header mb-4") do
        html_h2(heading, className = "fw-bold"),
        isnothing(subtitle) ? nothing : html_p(subtitle, className = "lead text-muted mb-0")
    end
end

"""
    section(title, children...; id, description, features)

A card around one demo. `features` is a short list of the Dash / Plotly / DBC
features the section covers; it is shown as badges so reviewers can see at a
glance what each block tests.
"""
function section(title, children...; id = nothing, description = nothing, features = String[])
    header = dbc_cardheader(className = "d-flex flex-wrap align-items-center gap-2") do
        html_h5(title, className = "mb-0 me-2"),
        [dbc_badge(f, color = "secondary", className = "feature-badge fw-normal") for f in features]...
    end
    body = dbc_cardbody([
        isnothing(description) ? nothing : html_p(description, className = "text-muted small"),
        children...,
    ])
    props = isnothing(id) ? (;) : (; id = id)
    return dbc_card([header, body]; className = "mb-4 shadow-sm", props...)
end

"Do-block form: `section(\"Title\"; features = [...]) do ... end`."
function section(f::Function, title::AbstractString; kwargs...)
    content = f()
    return content isa Tuple ? section(title, content...; kwargs...) : section(title, content; kwargs...)
end

"A `dcc_graph` in a card, the standard building block of the plot pages."
function graph_card(id, figure; title, features = String[], height = 380, config = nothing, description = nothing)
    graph_props = (; id = id, figure = figure, style = Dict("height" => "$(height)px"))
    isnothing(config) || (graph_props = merge(graph_props, (; config = config)))
    return section(title, dcc_graph(; graph_props...); features = features, description = description)
end

"Two-column responsive grid of cards."
grid2(items...) = dbc_row([dbc_col(item, xs = 12, lg = 6) for item in items])

"Three-column responsive grid of cards."
grid3(items...) = dbc_row([dbc_col(item, xs = 12, md = 6, xl = 4) for item in items])

"Pretty-printed JSON for showing callback payloads."
pretty(x) = isnothing(x) ? "null" : sprint(JSON3.pretty, JSON3.write(x))

"`<pre>` block used to display callback output."
output_pre(id; children = "") = html_pre(children, id = id, className = "output-pre")

"Standard figure margins used across the plot pages."
const TIGHT_MARGIN = attr(l = 40, r = 20, t = 50, b = 40)

"Layout with a title and sensible defaults for a card-sized figure."
fig_layout(title; kwargs...) = Layout(; title = attr(text = title, x = 0.02), margin = TIGHT_MARGIN, kwargs...)
