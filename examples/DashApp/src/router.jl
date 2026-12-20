# URL routing. Dash.jl has no built-in pages system, so routing is the classic
# Dash pattern: a `dcc_location` drives a callback that renders the page.

"Decode `%XX` escapes and `+` in a URL query component."
function unescape_uri(s::AbstractString)
    s = replace(s, '+' => ' ')
    out = IOBuffer()
    bytes = codeunits(s)
    n = length(bytes)
    k = 1
    while k <= n
        b = bytes[k]
        if b == UInt8('%') && k + 2 <= n
            hex = String(bytes[k+1:k+2])
            v = tryparse(UInt8, hex; base = 16)
            if !isnothing(v)
                write(out, v)
                k += 3
                continue
            end
        end
        write(out, b)
        k += 1
    end
    return String(take!(out))
end

"Parse `?a=1&b=two` into `Dict(\"a\" => \"1\", \"b\" => \"two\")`."
function parse_query(search)
    query = Dict{String,String}()
    (isnothing(search) || isempty(search)) && return query
    for part in split(lstrip(search, '?'), '&'; keepempty = false)
        kv = split(part, '='; limit = 2)
        key = unescape_uri(kv[1])
        query[key] = length(kv) == 2 ? unescape_uri(kv[2]) : ""
    end
    return query
end

"Breadcrumb items for a pathname, as `dbc_breadcrumb` expects them."
function breadcrumb_items(pathname, page)
    items = Any[Dict("label" => "Home", "href" => "/", "external_link" => false)]
    if isnothing(page)
        push!(items, Dict("label" => "Not found", "active" => true))
    elseif page.path != "/"
        push!(items, Dict("label" => page.group, "active" => false))
        push!(items, Dict("label" => page.name, "active" => true))
    end
    return items
end

"Render the page for a pathname and query string."
function render_page(pathname, search)
    page = find_page(pathname)
    query = parse_query(search)
    content = isnothing(page) ? not_found_layout(pathname) : page.layout(query)
    return content, breadcrumb_items(pathname, page)
end

function register_router_callbacks!(app)
    callback!(app,
        Output("page-content", "children"),
        Output("breadcrumb", "items"),
        Input("url", "pathname"),
        Input("url", "search"),
    ) do pathname, search
        return render_page(pathname, search)
    end
    return nothing
end


# --- Pages mode ----------------------------------------------------------------
# The same pages and URLs, routed by Dash Pages (`dash(use_pages = true)`).

"Extra routing input Pages hands to layouts: the requested pathname (used by the 404 page)."
const PAGES_PATHNAME_KEY = :dashapp_pathname

"""
    query_dict(kwargs) -> Dict{String,String}

Pages passes query parameters to a layout as keyword arguments (and joins repeated
keys into a vector). Page layouts expect the `Dict{String,String}` of
[`parse_query`](@ref), where the last value of a repeated key wins.
"""
function query_dict(kwargs)
    query = Dict{String,String}()
    for (k, v) in pairs(kwargs)
        k === PAGES_PATHNAME_KEY && continue
        query[String(k)] = String(v isa AbstractVector ? last(v) : v)
    end
    return query
end

"Register every [`Page`](@ref) and the 404 page through `Dash.register_page!`."
function register_pages!(app)
    for (i, page) in enumerate(PAGES)
        Dash.register_page!(app, page.path;
            layout = (; kwargs...) -> page.layout(query_dict(kwargs)),
            title = "DashApp · " * page.path,
            description = page.description,
            name = page.name,
            order = i,
        )
    end
    Dash.register_page!(app, "not_found_404";
        layout = (; kwargs...) -> begin
            pathname = get(kwargs, PAGES_PATHNAME_KEY, nothing)
            # A missing pathname is the home page for the manual router, but Pages
            # sends it to the 404 page; render home to keep the two the same.
            isnothing(pathname) ? find_page("/").layout(query_dict(kwargs)) : not_found_layout(pathname)
        end,
        title = (; kwargs...) -> "DashApp · " * string(get(kwargs, PAGES_PATHNAME_KEY, "404")),
        name = "Not found",
        not_found_404 = true,
    )

    # Pages renders the content; the breadcrumb is a separate callback on the same location.
    callback!(app,
        Output("breadcrumb", "items"),
        Input("_pages_location", "pathname"),
    ) do pathname
        return breadcrumb_items(pathname, find_page(pathname))
    end
    return nothing
end
