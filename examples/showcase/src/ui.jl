# Building blocks shared by every page.

const GREEN, PURPLE, INK, MUTED, RULE = "#2c7a2a", "#8a4aa8", "#14231b", "#5b6b61", "#dfe6df"

# Text with `code` in it, for short lines that do not need Markdown.
rich(text) = [isodd(i) ? part : html_code(part) for (i, part) in enumerate(split(text, '`'))]

"A page: a heading that says what you can do, a short introduction, then the demos."
page(title, lead, content...; class = "") =
    html_article([html_header([html_h1(title), html_p(lead, className = "lead")]), content...], className = "page $class")

"One feature: what it is, the working demo, what changed since 1.5, and the hidden instructions."
feature(title, text, demo...; then = nothing, now = nothing, how = nothing) = html_section(
    Any[
        html_h2(title), html_p(rich(text)),
        html_div(collect(Any, demo), className = "demo"),
        isnothing(then) ? nothing : then_now(then, now),
        how,
    ],
    className = "feature",
)

then_now(then, now) = html_dl(className = "then-now", [
    html_div([html_dt("In 1.5"), html_dd(rich(then))], className = "then"),
    html_div([html_dt("Now"), html_dd(rich(now))], className = "now"),
])

"Instructions, closed until someone asks for them. Mix Markdown strings and `code(...)` blocks."
how(id, parts...; label = "How to build this") = html_details(
    id = (type = "how", index = id), className = "how", open = false,
    [
        html_summary(label),
        html_div([p isa AbstractString ? dcc_markdown(p) : p for p in parts], className = "how-body"),
    ],
)

"A code block with a Copy button, filled from this app's own source."
code(name; lang = "julia", title = nothing) = code_text(snippet(name); id = name, lang, title)

code_text(text; id, lang = "julia", title = nothing) = html_div(className = "code", [
    html_div(className = "code-bar", [
        html_span(something(title, lang == "julia" ? "Julia" : lang == "javascript" ? "JavaScript" : "Terminal")),
        dcc_clipboard(content = text, id = (type = "copy", index = id), title = "Copy", className = "copy"),
    ]),
    dcc_markdown("```$lang\n$text\n```"),
])

button(text, id; kind = "primary", kwargs...) =
    html_button(text; id, n_clicks = 0, className = "button $kind", type = "button", kwargs...)

field(label, control; hint = nothing) =
    html_div([html_div(label, className = "field-label"), control, isnothing(hint) ? nothing : html_small(hint)], className = "field")

"Chart settings shared by every figure."
function chart_layout(; xtitle = "", ytitle = "", xaxis = (;), yaxis = (;), kwargs...)
    axis(title) = (title = (text = title, standoff = 8), gridcolor = RULE, zeroline = false, linecolor = "#b9c6bb", ticks = "")
    return merge((
        font = (family = "Schibsted Grotesk, system-ui, sans-serif", size = 14, color = MUTED),
        margin = (l = 56, r = 16, t = 16, b = 48),
        paper_bgcolor = "rgba(0,0,0,0)", plot_bgcolor = "rgba(0,0,0,0)",
        showlegend = false, hoverlabel = (font = (family = "Schibsted Grotesk, sans-serif",),),
        xaxis = merge(axis(xtitle), xaxis), yaxis = merge(axis(ytitle), yaxis),
    ), values(kwargs))
end

const PLAIN_CHART = (displayModeBar = false, responsive = true)

chart(id, figure; height = 320, config = PLAIN_CHART) =
    dcc_graph(; id, figure, config, style = (height = "$(height)px",))
