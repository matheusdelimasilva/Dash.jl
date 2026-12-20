"""
    Page

One routable page of the app.

- `path`: URL pathname, e.g. `/plots/basic`
- `name`: label in the sidebar
- `icon`: Bootstrap Icons class
- `group`: sidebar group heading
- `description`: one line shown on the home page
- `layout`: `query::Dict{String,String} -> Component`, called on every navigation
- `register_callbacks!`: `app -> nothing`, called once from `make_app`
"""
Base.@kwdef struct Page
    path::String
    name::String
    icon::String
    group::String = "General"
    description::String = ""
    layout::Function
    register_callbacks!::Function = app -> nothing
    in_nav::Bool = true
end

"Every page, in sidebar order."
const PAGES = Page[]

"Register a page. Paths must be unique."
function register_page!(page::Page)
    any(p -> p.path == page.path, PAGES) && error("Duplicate page path $(page.path)")
    push!(PAGES, page)
    return page
end

"Look a page up by pathname. Trailing slashes are ignored."
function find_page(pathname)
    path = isnothing(pathname) || isempty(pathname) ? "/" : String(pathname)
    path = path == "/" ? path : rstrip(path, '/')
    idx = findfirst(p -> p.path == path, PAGES)
    return isnothing(idx) ? nothing : PAGES[idx]
end
