export register_page!, page_registry, page_container, get_relative_path, strip_relative_path

const _PAGES_ID_LOCATION = "_pages_location"
const _PAGES_ID_CONTENT = "_pages_content"
const _PAGES_ID_STORE = "_pages_store"
const _PAGES_ID_DUMMY = "_pages_dummy"
const _PAGES_IMAGE_EXTENSIONS = ("apng", "avif", "gif", "jpeg", "jpg", "png", "svg", "webp")

const _PAGES_CLIENTSIDE_TITLE_META_JS = """
function(data) {
    if (!data) {
        return window.dash_clientside.no_update;
    }
    if (data.title !== undefined && data.title !== null) {
        document.title = data.title;
        var ogTitle = document.querySelector('meta[property="og:title"]');
        if (ogTitle) { ogTitle.setAttribute('content', data.title); }
        var twTitle = document.querySelector('meta[property="twitter:title"]');
        if (twTitle) { twTitle.setAttribute('content', data.title); }
    }
    if (data.description !== undefined && data.description !== null) {
        var desc = document.querySelector('meta[name="description"]');
        if (desc) { desc.setAttribute('content', data.description); }
        var ogDesc = document.querySelector('meta[property="og:description"]');
        if (ogDesc) { ogDesc.setAttribute('content', data.description); }
        var twDesc = document.querySelector('meta[property="twitter:description"]');
        if (twDesc) { twDesc.setAttribute('content', data.description); }
    }
    return null;
}
"""

"""
    page_container(; id = nothing, kwargs...)

Create the default multi-page container component containing the internal
`dcc_location`, page content `html_div`, metadata `dcc_store`, and dummy `html_div`
used by Dash Pages.
"""
function page_container(; id = nothing, kwargs...)
    children = Component[
        dcc_location(id = _PAGES_ID_LOCATION, refresh = "callback-nav"),
        html_div(id = _PAGES_ID_CONTENT, disable_n_clicks = true),
        dcc_store(id = _PAGES_ID_STORE),
        html_div(id = _PAGES_ID_DUMMY, disable_n_clicks = true),
    ]
    return isnothing(id) ? html_div(children; kwargs...) : html_div(children; id = id, kwargs...)
end

"""
    page_registry(app::DashApp)

Return the per-app `OrderedDict{String, Dict{String, Any}}` of registered pages.
"""
page_registry(app::DashApp) = app.page_registry

"""
    get_relative_path(app::DashApp, path::AbstractString)

Prepend `app.config.requests_pathname_prefix` to a leading-slash `path`.
"""
function DashBase.get_relative_path(app::DashApp, path::AbstractString)
    requests_pathname = get_setting(app, :requests_pathname_prefix)
    if requests_pathname == "/" && isempty(path)
        return "/"
    end
    if requests_pathname != "/" && isempty(path)
        return requests_pathname
    end
    if !startswith(path, "/")
        error("Paths that aren't prefixed with a leading `/` are not supported. You supplied: $(path)")
    end
    return string(rstrip(requests_pathname, '/'), "/", lstrip(path, '/'))
end

"""
    strip_relative_path(app::DashApp, path::Union{AbstractString, Nothing})

Strip `app.config.requests_pathname_prefix` and leading/trailing slashes from `path`.
Returns `nothing` if `path === nothing`.
"""
function strip_relative_path(app::DashApp, path::Union{AbstractString, Nothing})
    isnothing(path) && return nothing
    prefix = get_setting(app, :requests_pathname_prefix)
    return _strip_prefix_path(prefix, path, "requests_pathname_prefix")
end

function _strip_route_path(app::DashApp, path::AbstractString)
    prefix = get_setting(app, :routes_pathname_prefix)
    return _strip_prefix_path(prefix, path, "routes_pathname_prefix")
end

function _strip_prefix_path(prefix::AbstractString, path::AbstractString, label::AbstractString)
    if prefix == "/"
        if !startswith(path, "/")
            error("Paths that aren't prefixed with `$(label)` are not supported. You supplied: $(path) and `$(label)` was $(prefix)")
        end
        return String(strip(path, '/'))
    end
    prefix_trimmed = rstrip(prefix, '/')
    if path == prefix_trimmed
        return ""
    elseif startswith(path, prefix)
        return String(strip(path[ncodeunits(prefix) + 1:end], '/'))
    else
        error("Paths that aren't prefixed with `$(label)` are not supported. You supplied: $(path) and `$(label)` was $(prefix)")
    end
end

function _normalize_page_path(path::AbstractString)
    p = strip(String(path))
    isempty(p) && return "/"
    if !startswith(p, "/")
        p = "/" * p
    end
    p == "/" && return "/"
    stripped = rstrip(p, '/')
    return isempty(stripped) ? "/" : String(stripped)
end

function _extract_template_vars(template::AbstractString)
    vars = String[]
    for m in eachmatch(r"<([^<>]*)>", template)
        push!(vars, String(m.captures[1]))
    end
    return vars
end

function _validate_path_template(template::AbstractString)
    cleaned = replace(template, r"<[^<>]*>" => "")
    if occursin('<', cleaned) || occursin('>', cleaned)
        error("Malformed angle brackets in `path_template`: \"$(template)\".")
    end
    vars = _extract_template_vars(template)
    seen = Set{String}()
    for name in vars
        if isempty(name) || !Base.isidentifier(name)
            error("`$(name)` is not a valid Julia identifier in `path_template`: \"$(template)\".")
        end
        if name in seen
            error("Duplicate variable name `$(name)` in `path_template`: \"$(template)\".")
        end
        push!(seen, name)
    end
    return vars
end

function _escape_regex_literal(s::AbstractString)
    io = IOBuffer()
    for c in s
        if c in ('\\', '.', '+', '*', '?', '^', '$', '(', ')', '[', ']', '{', '}', '|')
            write(io, '\\')
        end
        write(io, c)
    end
    return String(take!(io))
end

function _compile_segment_regex(t_seg::AbstractString)
    static_parts = split(t_seg, r"<[^<>]*>")
    pattern = string("^", join(_escape_regex_literal.(static_parts), "(.+)"), "\$")
    return Regex(pattern, "s")
end

function _parse_path_variables(raw_path_id::AbstractString, template_id::AbstractString)
    t_segs = isempty(template_id) ? SubString{String}[] : split(template_id, '/')
    p_segs = isempty(raw_path_id) ? SubString{String}[] : split(raw_path_id, '/')
    length(t_segs) != length(p_segs) && return nothing

    result = Dict{String, String}()
    for (t_seg, p_seg) in zip(t_segs, p_segs)
        decoded_seg = HTTP.URIs.unescapeuri(String(p_seg))
        vars = _extract_template_vars(t_seg)
        if isempty(vars)
            decoded_seg != t_seg && return nothing
        elseif length(vars) == 1 && t_seg == "<$(vars[1])>"
            isempty(decoded_seg) && return nothing
            result[vars[1]] = decoded_seg
        else
            rx = _compile_segment_regex(t_seg)
            m = match(rx, decoded_seg)
            isnothing(m) && return nothing
            for (name, val) in zip(vars, m.captures)
                result[name] = String(val)
            end
        end
    end
    return result
end

function _decode_query_component(s::AbstractString)
    return HTTP.URIs.unescapeuri(replace(s, '+' => ' '))
end

function _parse_query_string(search::Union{AbstractString, Nothing})
    result = Dict{String, Any}()
    (isnothing(search) || isempty(search)) && return result
    qs = startswith(search, "?") ? search[2:end] : String(search)
    isempty(qs) && return result

    collected = Dict{String, Vector{String}}()
    for part in split(qs, '&'; keepempty = false)
        kv = split(part, '='; limit = 2)
        key = _decode_query_component(kv[1])
        isempty(key) && continue
        val = length(kv) == 2 ? _decode_query_component(kv[2]) : ""
        push!(get!(collected, key, String[]), val)
    end
    for (k, vals) in collected
        result[k] = length(vals) == 1 ? vals[1] : vals
    end
    return result
end

function _invoke_page_callable(f::Function, kwargs_dict::AbstractDict{Symbol, Any})
    if isempty(kwargs_dict)
        return f()
    end
    ms = methods(f, Tuple{})
    if isempty(ms)
        return f(; kwargs_dict...)
    end
    accepts_any = false
    accepted = Set{Symbol}()
    for m in ms
        for kw in Base.kwarg_decl(m)
            kw_str = String(kw)
            if endswith(kw_str, "...")
                accepts_any = true
                break
            end
            push!(accepted, kw)
        end
        accepts_any && break
    end
    if accepts_any
        return f(; kwargs_dict...)
    end
    filtered = Pair{Symbol, Any}[k => v for (k, v) in kwargs_dict if k in accepted]
    if isempty(filtered)
        return f()
    end
    return f(; filtered...)
end

function _infer_page_name(path_or_key::AbstractString)
    cleaned = replace(String(path_or_key), r"<[^<>]*>" => "")
    parts = [p for p in split(cleaned, ('/', '.')) if !isempty(p)]
    isempty(parts) && return "Home"
    raw = replace(parts[end], '_' => ' ', '-' => ' ')
    isempty(raw) && return "Home"
    return uppercasefirst(raw)
end

function _infer_page_image(app::DashApp, key::AbstractString)
    assets_folder = get_assets_path(app)
    isdir(assets_folder) || return nothing
    page_id = split(strip(String(key), '/'), ('/', '.'))[end]
    app_file = nothing
    logo_file = nothing
    for fn in readdir(assets_folder)
        isfile(joinpath(assets_folder, fn)) || continue
        dot_idx = findfirst('.', fn)
        isnothing(dot_idx) && continue
        base = fn[1:prevind(fn, dot_idx)]
        ext = lowercase(fn[nextind(fn, dot_idx):end])
        ext in _PAGES_IMAGE_EXTENSIONS || continue
        if !isempty(page_id) && (base == page_id || base == replace(page_id, '_' => '-'))
            return fn
        end
        if base == "app"
            app_file = fn
        elseif base == "logo"
            logo_file = fn
        end
    end
    return isnothing(app_file) ? logo_file : app_file
end

function _sort_page_registry!(registry::OrderedDict{String, Dict{String, Any}}, app::DashApp)
    order_supplied = any(p -> !isnothing(p["supplied_order"]), values(registry))
    for p in values(registry)
        p["order"] = (p["path"] == "/" && !order_supplied) ? 0 : p["supplied_order"]
        p["relative_path"] = get_relative_path(app, p["path"])
    end

    entries = collect(pairs(registry))
    sort!(entries; by = pair -> begin
        p = pair.second
        ord = p["order"]
        is_none = isnothing(ord)
        num_ord = ord isa Real ? Float64(ord) : Inf
        str_ord = is_none ? "" : string(ord)
        (is_none, num_ord, str_ord, p["module"])
    end)

    empty!(registry)
    for (k, v) in entries
        registry[k] = v
    end
    return registry
end

function _normalize_redirects(redirect_from)
    isnothing(redirect_from) && return nothing
    if redirect_from isa AbstractString
        return String[_normalize_page_path(redirect_from)]
    end
    return String[_normalize_page_path(r) for r in redirect_from]
end

"""
    register_page!(app::DashApp, path::AbstractString;
        layout = nothing,
        path_template = nothing,
        name = nothing,
        order = nothing,
        title = nothing,
        description = nothing,
        image = nothing,
        image_url = nothing,
        redirect_from = nothing,
        module_name = nothing,
        not_found_404 = false,
        kwargs...)

Register a page on an opt-in multi-page `app` created with `dash(use_pages = true)`.
Supports variable path segments such as `"/report/<id>"` (either in `path` or via
`path_template`), callable `layout` / `title` / `description` receiving path variables
and URL query parameters as keyword arguments, `redirect_from` paths, and custom 404 pages.
"""
function register_page!(
    app::DashApp,
    path::AbstractString;
    layout = nothing,
    path_template::Union{Nothing, AbstractString} = nothing,
    name::Union{Nothing, AbstractString} = nothing,
    order = nothing,
    title = nothing,
    description = nothing,
    image::Union{Nothing, AbstractString} = nothing,
    image_url::Union{Nothing, AbstractString} = nothing,
    redirect_from = nothing,
    module_name::Union{Nothing, AbstractString} = nothing,
    not_found_404::Bool = false,
    kwargs...
)
    app.use_pages || error("`register_page!` requires `dash(use_pages = true)`.")

    supplied_path = String(path)
    is_404 = not_found_404
    effective_module = isnothing(module_name) ? supplied_path : String(module_name)

    if supplied_path == "not_found_404"
        is_404 = true
        effective_module = isnothing(module_name) ? "not_found_404" : String(module_name)
        supplied_path_for_route = "/not-found-404"
    else
        supplied_path_for_route = supplied_path
    end

    if split(effective_module, '.')[end] == "not_found_404"
        is_404 = true
    end

    resolved_template = path_template
    if isnothing(resolved_template) && occursin(r"<[^<>]*>", supplied_path_for_route)
        resolved_template = _normalize_page_path(supplied_path_for_route)
        concrete_path = _normalize_page_path(replace(resolved_template, r"<[^<>]*>" => "none"))
    elseif !isnothing(resolved_template)
        resolved_template = _normalize_page_path(resolved_template)
        concrete_path = _normalize_page_path(supplied_path_for_route)
    else
        concrete_path = _normalize_page_path(supplied_path_for_route)
    end

    if !isnothing(resolved_template)
        _validate_path_template(resolved_template)
    end

    resolved_name = isnothing(name) ? _infer_page_name(supplied_path_for_route) : String(name)
    resolved_title = if !isnothing(title)
        title
    elseif app.title != "Dash"
        app.title
    else
        resolved_name
    end
    resolved_description = if !isnothing(description)
        description
    else
        app.description
    end
    resolved_image = isnothing(image) ? _infer_page_image(app, effective_module) : String(image)
    normalized_redirects = _normalize_redirects(redirect_from)

    if !isnothing(normalized_redirects)
        for src in normalized_redirects
            app.page_redirects[src] = concrete_path
        end
    end

    page = Dict{String, Any}(
        "module" => effective_module,
        "supplied_path" => supplied_path,
        "path_template" => resolved_template,
        "path" => concrete_path,
        "relative_path" => get_relative_path(app, concrete_path),
        "supplied_name" => name,
        "name" => resolved_name,
        "supplied_title" => title,
        "title" => resolved_title,
        "supplied_description" => description,
        "description" => resolved_description,
        "supplied_image" => image,
        "image" => resolved_image,
        "image_url" => isnothing(image_url) ? nothing : String(image_url),
        "order" => order,
        "supplied_order" => order,
        "redirect_from" => normalized_redirects,
        "layout" => layout,
        "supplied_layout" => layout,
        "not_found_404" => is_404,
    )
    for (k, v) in kwargs
        page[String(k)] = v
    end

    app.page_registry[effective_module] = page
    _sort_page_registry!(app.page_registry, app)
    return page
end

function register_page!(layout::Function, app::DashApp, path::AbstractString; kwargs...)
    return register_page!(app, path; layout = layout, kwargs...)
end

function _find_404_page(app::DashApp)
    for page in values(app.page_registry)
        if get(page, "not_found_404", false) == true ||
           split(page["module"], '.')[end] == "not_found_404" ||
           get(page, "id", nothing) == "not_found_404"
            return page
        end
    end
    return nothing
end

function _follow_page_redirect(app::DashApp, path_id::AbstractString)
    current = isempty(path_id) ? "/" : "/" * path_id
    for _ in 1:8
        target = get(app.page_redirects, current, nothing)
        isnothing(target) && break
        target == current && break
        current = target
    end
    return String(strip(current, '/'))
end

function _path_to_page(app::DashApp, raw_path_id::AbstractString; follow_redirects::Bool = false)
    decoded_id = HTTP.URIs.unescapeuri(String(raw_path_id))
    lookup_raw = String(raw_path_id)
    lookup_decoded = decoded_id
    if follow_redirects
        redirected = _follow_page_redirect(app, decoded_id)
        if redirected != decoded_id
            lookup_raw = redirected
            lookup_decoded = redirected
        end
    end

    # Pass 1: exact match on static (non-template) pages
    for page in values(app.page_registry)
        if isnothing(page["path_template"]) && strip(page["path"], '/') == lookup_decoded
            return page, nothing
        end
    end

    # Pass 2: path_template matching (preserve encoded slashes inside single segments)
    for page in values(app.page_registry)
        tmpl = page["path_template"]
        if !isnothing(tmpl)
            template_id = String(strip(tmpl, '/'))
            vars = _parse_path_variables(lookup_raw, template_id)
            if !isnothing(vars)
                return page, vars
            end
        end
    end

    # Pass 3: exact match on concrete path of template pages (when concrete path differs from template)
    for page in values(app.page_registry)
        if !isnothing(page["path_template"]) && strip(page["path"], '/') == lookup_decoded
            return page, nothing
        end
    end

    return nothing, nothing
end

function _lookup_redirect_for_request(app::DashApp, request::HTTP.Request)
    isempty(app.page_redirects) && return nothing
    raw_path = HTTP.URIs.unescapeuri(HTTP.URI(request.target).path)
    path_id = try
        _strip_route_path(app, raw_path)
    catch
        return nothing
    end
    norm_path = isempty(path_id) ? "/" : "/" * path_id
    target = get(app.page_redirects, norm_path, nothing)
    isnothing(target) && return nothing
    return get_relative_path(app, target)
end

function _build_page_kwargs(
    path_variables::Union{Nothing, AbstractDict},
    query_parameters::AbstractDict = Dict{String, Any}(),
    extra_inputs::AbstractDict{Symbol, Any} = Dict{Symbol, Any}()
)
    merged = Dict{Symbol, Any}()
    for (k, v) in query_parameters
        merged[Symbol(k)] = v
    end
    for (k, v) in extra_inputs
        merged[k] = v
    end
    if !isnothing(path_variables)
        for (k, v) in path_variables
            merged[Symbol(k)] = v
        end
    end
    return merged
end

function _resolve_text_prop(val, kwargs_dict::AbstractDict{Symbol, Any})
    resolved = val isa Function ? _invoke_page_callable(val, kwargs_dict) : val
    return isnothing(resolved) ? "" : string(resolved)
end

function _page_image_url(app::DashApp, request::HTTP.Request, image, supplied_image_url)
    if !isnothing(supplied_image_url) && !isempty(supplied_image_url)
        return String(supplied_image_url)
    end
    if !isnothing(image) && !isempty(image)
        img_str = String(image)
        if startswith(img_str, "http://") || startswith(img_str, "https://")
            return img_str
        end
        ext_path = get_setting(app, :assets_external_path)
        rel_url = if !isnothing(ext_path) && !isempty(ext_path)
            string(rstrip(ext_path, '/'), "/", lstrip(get_setting(app, :assets_url_path), '/'), "/", lstrip(img_str, '/'))
        else
            asset_path(app, lstrip(img_str, '/'))
        end
        host = HTTP.header(request, "Host", "")
        if !isempty(host) && !startswith(rel_url, "http://") && !startswith(rel_url, "https://")
            proto = HTTP.header(request, "X-Forwarded-Proto", "http")
            return string(proto, "://", host, "/", lstrip(rel_url, '/'))
        end
        return rel_url
    end
    return ""
end

function _request_full_url(request::HTTP.Request)
    host = HTTP.header(request, "Host", "")
    if !isempty(host)
        proto = HTTP.header(request, "X-Forwarded-Proto", "http")
        return string(proto, "://", host, request.target)
    end
    return String(request.target)
end

function _resolve_page_head(app::DashApp, request::HTTP.Request)
    title_val = app.title
    desc_val = app.description
    image_val = app.image
    supplied_image_url = nothing
    path_variables = nothing

    uri = HTTP.URI(request.target)
    query_parameters = _parse_query_string(uri.query)

    if app.use_pages
        path_id = try
            _strip_route_path(app, uri.path)
        catch
            ""
        end
        page, path_variables = _path_to_page(app, path_id)
        if isnothing(page)
            page = _find_404_page(app)
        end
        if !isnothing(page)
            title_val = get(page, "title", title_val)
            desc_val = get(page, "description", desc_val)
            page_image = get(page, "image", nothing)
            if !isnothing(page_image)
                image_val = page_image
            end
            supplied_image_url = get(page, "image_url", nothing)
        end
    end

    kw = _build_page_kwargs(path_variables, query_parameters)
    title_str = _resolve_text_prop(title_val, kw)
    desc_str = _resolve_text_prop(desc_val, kw)
    image_url = _page_image_url(app, request, image_val, supplied_image_url)
    req_url = _request_full_url(request)

    meta = Vector{Pair{String, String}}[
        ["name" => "description", "content" => desc_str],
        ["property" => "twitter:card", "content" => "summary_large_image"],
        ["property" => "twitter:url", "content" => req_url],
        ["property" => "twitter:title", "content" => title_str],
        ["property" => "twitter:description", "content" => desc_str],
        ["property" => "twitter:image", "content" => image_url],
        ["property" => "og:title", "content" => title_str],
        ["property" => "og:type", "content" => "website"],
        ["property" => "og:description", "content" => desc_str],
        ["property" => "og:image", "content" => image_url],
    ]

    return (title = title_str, description = desc_str, meta = meta)
end

function _route_page(app::DashApp, pathname_, search_, extra_inputs::AbstractDict{Symbol, Any} = Dict{Symbol, Any}())
    query_parameters = _parse_query_string(search_)
    raw_pathname = isnothing(pathname_) ? nothing : string(pathname_)

    path_id = if isnothing(raw_pathname)
        nothing
    else
        try
            strip_relative_path(app, raw_pathname)
        catch
            nothing
        end
    end

    page, path_variables = isnothing(path_id) ? (nothing, nothing) : _path_to_page(app, path_id; follow_redirects = true)

    if isnothing(page)
        not_found = _find_404_page(app)
        if !isnothing(not_found)
            layout_val = not_found["layout"]
            title_val = not_found["title"]
            desc_val = get(not_found, "description", app.description)
        else
            layout_val = html_h1("404 - Page not found")
            title_val = app.title
            desc_val = app.description
        end
    else
        layout_val = get(page, "layout", "")
        title_val = page["title"]
        desc_val = get(page, "description", app.description)
    end

    kw = _build_page_kwargs(path_variables, query_parameters, extra_inputs)
    resolved_layout = layout_val isa Function ? _invoke_page_callable(layout_val, kw) : layout_val
    resolved_title = _resolve_text_prop(title_val, kw)
    resolved_desc = _resolve_text_prop(desc_val, kw)

    return (
        resolved_layout,
        Dict{String, Any}(
            "title" => resolved_title,
            "description" => resolved_desc,
        ),
    )
end

function _has_component_id(comp::Component, target_id::AbstractString)
    if hasproperty(comp, :id) && !isnothing(comp.id) && string(comp.id) == target_id
        return true
    end
    if hasproperty(comp, :children) && !isnothing(comp.children)
        return _has_component_id(comp.children, target_id)
    end
    return false
end
function _has_component_id(children::Union{AbstractVector, Tuple}, target_id::AbstractString)
    return any(c -> _has_component_id(c, target_id), children)
end
_has_component_id(other, target_id::AbstractString) = false

function _validate_pages_registry(app::DashApp)
    static_paths = Dict{String, Vector{String}}()
    templates = Dict{String, Vector{String}}()

    for (mod, page) in app.page_registry
        if isnothing(get(page, "layout", nothing))
            error("No layout in page `$(mod)` in `page_registry(app)`.")
        end
        tmpl = page["path_template"]
        if isnothing(tmpl)
            push!(get!(static_paths, page["path"], String[]), mod)
        else
            push!(get!(templates, tmpl, String[]), mod)
        end
    end

    for (p, mods) in static_paths
        if length(mods) > 1
            error("Pages $(mods) have duplicate path `$(p)`.")
        end
    end
    for (t, mods) in templates
        if length(mods) > 1
            error("Pages $(mods) have duplicate path_template `$(t)`.")
        end
    end
end

function _append_layout_items!(dest::Vector{Any}, item)
    if item isa Union{AbstractVector, Tuple}
        for sub in item
            push!(dest, sub)
        end
    elseif !isnothing(item)
        push!(dest, item)
    end
    return dest
end

function _build_pages_validation_layout(app::DashApp, resolved_app_layout)
    items = Any[]
    for page in values(app.page_registry)
        page_layout = page["layout"]
        if page_layout isa Function
            placeholder_kw = Dict{Symbol, Any}()
            tmpl = page["path_template"]
            if !isnothing(tmpl)
                for var in _extract_template_vars(tmpl)
                    placeholder_kw[Symbol(var)] = "none"
                end
            end
            try
                _append_layout_items!(items, _invoke_page_callable(page_layout, placeholder_kw))
            catch
                # Skip dynamic page layouts that require runtime-only arguments
            end
        else
            _append_layout_items!(items, page_layout)
        end
    end
    _append_layout_items!(items, resolved_app_layout)
    return html_div(items)
end

function setup_pages!(app::DashApp)
    app.use_pages || return nothing

    _validate_pages_registry(app)

    if isnothing(app.layout)
        app.layout = page_container()
    end

    resolved_app_layout = app.layout isa Function ? app.layout() : app.layout
    if !_has_component_id(resolved_app_layout, _PAGES_ID_CONTENT)
        error("`page_container()` not found in the layout.")
    end

    if !app.pages_setup_done
        inputs = Input[
            Input(_PAGES_ID_LOCATION, "pathname"),
            Input(_PAGES_ID_LOCATION, "search"),
        ]
        states = State[]
        extra_input_names = Symbol[]
        extra_state_names = Symbol[]
        for (k, dep) in app.routing_callback_inputs
            if dep isa Input
                push!(inputs, dep)
                push!(extra_input_names, k)
            elseif dep isa State
                push!(states, dep)
                push!(extra_state_names, k)
            end
        end

        if isempty(extra_input_names) && isempty(extra_state_names)
            callback!(
                app,
                [Output(_PAGES_ID_CONTENT, "children"), Output(_PAGES_ID_STORE, "data")],
                inputs,
                states;
                prevent_initial_call = true,
            ) do pathname_, search_
                return _route_page(app, pathname_, search_)
            end
        else
            ordered_extra_names = vcat(extra_input_names, extra_state_names)
            callback!(
                app,
                [Output(_PAGES_ID_CONTENT, "children"), Output(_PAGES_ID_STORE, "data")],
                inputs,
                states;
                prevent_initial_call = true,
            ) do pathname_, search_, extra_vals...
                extra_dict = Dict{Symbol, Any}()
                for (name, val) in zip(ordered_extra_names, extra_vals)
                    extra_dict[name] = val
                end
                return _route_page(app, pathname_, search_, extra_dict)
            end
        end

        callback!(
            _PAGES_CLIENTSIDE_TITLE_META_JS,
            app,
            Output(_PAGES_ID_DUMMY, "children"),
            Input(_PAGES_ID_STORE, "data");
            prevent_initial_call = true,
        )

        setfield!(app, :pages_setup_done, true)
    end

    if !get_setting(app, :suppress_callback_exceptions) && isnothing(app.validation_layout)
        setfield!(app, :validation_layout, _build_pages_validation_layout(app, resolved_app_layout))
    end

    return nothing
end
