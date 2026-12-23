function resource_url(app::DashApp, resource::AppRelativeResource)
    prefix = get_setting(app, :requests_pathname_prefix)
    return string(prefix,
         "_dash-component-suites/",
         resource.namespace,
         "/",
         build_fingerprint(resource.relative_path, resource.version, resource.ts)
     )
end

#TODO move to somewhere
function asset_path(app::DashApp, path::AbstractString)
    return string(
        get_setting(app, :requests_pathname_prefix),
        lstrip(get_setting(app, :assets_url_path), '/'),
        "/",
        path
    )
end

resource_url(app::DashApp, resource::AppExternalResource) = resource.url
function resource_url(app::DashApp, resource::AppAssetResource)
    return string(
        asset_path(app, resource.path),
        "?m=", resource.ts
    )
end

make_css_tag(url::String) = """<link rel="stylesheet" href="$(url)">"""
make_css_tag(app::DashApp, resource::AppCustomResource) = format_tag("link", resource.params, opened = true)

make_css_tag(app::DashApp, resource::AppResource) = make_css_tag(resource_url(app, resource))

make_script_tag(url::String) = """<script src="$(url)"></script>"""
make_script_tag(app::DashApp, resource::AppCustomResource) = format_tag("script", resource.params)
make_script_tag(app::DashApp, resource::AppResource) = make_script_tag(resource_url(app, resource))
make_inline_script_tag(script::String) = """<script>$(script)</script>"""

function _escape_html(s::AbstractString)
    io = IOBuffer()
    for c in s
        if c == '&'
            write(io, "&amp;")
        elseif c == '<'
            write(io, "&lt;")
        elseif c == '>'
            write(io, "&gt;")
        elseif c == '"'
            write(io, "&quot;")
        elseif c == '\''
            write(io, "&#x27;")
        else
            write(io, c)
        end
    end
    return String(take!(io))
end

function _format_meta_tag(attrs::Vector{Pair{String, String}}; sanitize::Bool = true)
    attr_str = join(
        [string(k, "=\"", sanitize ? _escape_html(v) : v, "\"") for (k, v) in attrs],
        " "
    )
    return "<meta $(attr_str)>"
end

function _app_social_image_url(app::DashApp)
    img = app.image
    (isnothing(img) || isempty(img)) && return ""
    img_str = String(img)
    if startswith(img_str, "http://") || startswith(img_str, "https://")
        return img_str
    end
    ext_path = get_setting(app, :assets_external_path)
    if !isnothing(ext_path) && !isempty(ext_path)
        return string(
            rstrip(ext_path, '/'),
            "/",
            lstrip(get_setting(app, :assets_url_path), '/'),
            "/",
            lstrip(img_str, '/')
        )
    end
    return asset_path(app, lstrip(img_str, '/'))
end

function _app_social_meta(app::DashApp)
    if app.use_pages || !get_setting(app, :include_pages_meta)
        return Vector{Pair{String, String}}[]
    end
    has_desc = !isempty(app.description)
    has_img = !isnothing(app.image) && !isempty(app.image)
    (has_desc || has_img) || return Vector{Pair{String, String}}[]

    title_str = app.title
    desc_str = app.description
    image_url = _app_social_image_url(app)
    app_url = get_setting(app, :requests_pathname_prefix)

    return Vector{Pair{String, String}}[
        ["name" => "description", "content" => desc_str],
        ["property" => "twitter:card", "content" => "summary_large_image"],
        ["property" => "twitter:url", "content" => app_url],
        ["property" => "twitter:title", "content" => title_str],
        ["property" => "twitter:description", "content" => desc_str],
        ["property" => "twitter:image", "content" => image_url],
        ["property" => "og:title", "content" => title_str],
        ["property" => "og:type", "content" => "website"],
        ["property" => "og:description", "content" => desc_str],
        ["property" => "og:image", "content" => image_url],
    ]
end

function metas_html(
    app::DashApp;
    page_meta::Vector{Vector{Pair{String, String}}} = Vector{Pair{String, String}}[]
)
    meta_tags = app.config.meta_tags
    has_ie_compat = any(meta_tags) do tag
        get(tag, "http-equiv", "") == "X-UA-Compatible"
    end
    has_charset = any(tag -> haskey(tag, "charset"), meta_tags)
    has_viewport = any(tag -> get(tag, "name", "") == "viewport", meta_tags)

    social_meta = isempty(page_meta) ? _app_social_meta(app) : page_meta

    result = String[]
    for tag in social_meta
        push!(result, _format_meta_tag(tag; sanitize = true))
    end
    !has_ie_compat && push!(result, "<meta http-equiv=\"X-UA-Compatible\" content=\"IE=edge\">")
    !has_charset && push!(result, "<meta charset=\"UTF-8\">")
    !has_viewport && push!(result, "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">")

    append!(result, format_tag.("meta", meta_tags, opened = true))
    return join(result, "\n        ")

end

function css_html(app::DashApp, resources::ApplicationResources)
     join(
         make_css_tag.(Ref(app), resources.css), "\n       "
         )
end

function scripts_html(app::DashApp, resources::ApplicationResources)
    include_string = join(
         vcat(
            make_script_tag.(Ref(app), resources.js),
            make_inline_script_tag.(app.inline_scripts)
        ),
         "\n       "
        )

end

app_entry_html() = """
<div id="react-entry-point">
    <div class="_dash-loading">
        Loading...
    </div>
</div>
"""

_dash_version_url() = get(ENV, "DASH_VERSION_URL", "")

function config_html(app::DashApp, children_props = _metadata.children_props)
    serve_locally = get_setting(app, :serve_locally)
    ui = get_devsetting(app, :ui)
    config = Dict{Symbol, Any}(
        :url_base_pathname => get_setting(app, :url_base_pathname),
        :requests_pathname_prefix => get_setting(app, :requests_pathname_prefix),
        :ui => ui,
        :props_check => get_devsetting(app, :props_check),
        # Plotly's version service reports Python releases, so the check stays off
        # unless DASH_VERSION_URL names an endpoint for this package.
        :disable_version_check => get_devsetting(app, :disable_version_check) || isempty(_dash_version_url()),
        :show_undo_redo => get_setting(app, :show_undo_redo),
        :suppress_callback_exceptions => get_setting(app, :suppress_callback_exceptions),
        :update_title => get_setting(app, :update_title),
        :children_props => children_props,
        :serve_locally => serve_locally,
        :dash_version => string(_metadata.dash["version"]),
        :python_version => "Julia $(VERSION)",
        :dash_version_url => _dash_version_url(),
        :ddk_version => nothing,
        :plotly_version => _metadata.plotly_version,
        :plotly_cloud_installed => true,
        :validate_callbacks => ui,
        :csrf_token_name => "_csrf_token",
        :csrf_header_name => "X-CSRFToken",
        :end_id => _mint_end_id(app),
        :websocket => (
            enabled = get_setting(app, :websocket_callbacks),
            url = string(get_setting(app, :requests_pathname_prefix), "_dash-ws-callback"),
            worker_url = _worker_url(app, "dash-renderer/build/dash-ws-worker.js"),
            inactivity_timeout = get_setting(app, :websocket_inactivity_timeout),
            heartbeat_interval = get_setting(app, :websocket_heartbeat_interval),
        ),
        :stream => get_setting(app, :stream_multiplexed) ? (
            enabled = true,
            worker_url = _worker_url(app, "dash-renderer/build/dash-stream-worker.js"),
            mode = "stream",
            poll_interval = get_setting(app, :stream_poll_interval),
        ) : (
            enabled = false,
        )
    )
    if !serve_locally && !isnothing(_metadata.plotlyjs_url)
        config[:plotlyjs_url] = _metadata.plotlyjs_url
    end
    if !isnothing(app.validation_layout) && !get_setting(app, :suppress_callback_exceptions)
        config[:validation_layout] = layout_data(app.validation_layout)
    end
    if ui
        config[:dev_tools] = Hooks.devtools_config(app)
    end
    if get_devsetting(app, :hot_reload)
        config[:hot_reload] = (
            interval = trunc(Int, get_devsetting(app, :hot_reload_interval) * 1000),
            max_retry = get_devsetting(app, :hot_reload_max_retry)
        )
    end
    return """<script id="_dash-config" type="application/json">$(JSON3.write(config))</script>"""
end


renderer_html() = """<script id="_dash-renderer" type="application/javascript">var renderer = new DashRenderer();</script>"""

function favicon_html(app::DashApp, resources::ApplicationResources)
    favicon_url = if !isnothing(resources.favicon)
        asset_path(app, resources.favicon.path)
    else
        "$(get_setting(app, :requests_pathname_prefix))_favicon.ico?v=$(_metadata.dash["version"])"
    end
    return format_tag(
        "link",
        Dict(
            "rel" => "icon",
            "type" => "image/x-icon",
            "href" => favicon_url
        ),
        opened = true
        )
end


function index_page(
    app::DashApp,
    resources::ApplicationResources;
    request::Union{HTTP.Request, Nothing} = nothing
)
    page_title = app.title
    page_meta = Vector{Pair{String, String}}[]

    if app.use_pages && !isnothing(request)
        resolved = _resolve_page_head(app, request)
        page_title = _escape_html(resolved.title)
        if get_setting(app, :include_pages_meta)
            page_meta = resolved.meta
        end
    elseif !isnothing(request) && get_setting(app, :include_pages_meta) && (!isempty(app.description) || !isnothing(app.image))
        resolved = _resolve_page_head(app, request)
        page_meta = resolved.meta
    end

    result = interpolate_string(app.index_string,
        metas = metas_html(app; page_meta = page_meta),
        title = page_title,
        favicon = favicon_html(app, resources),
        css = css_html(app, resources),
        app_entry = app_entry_html(),
        config = config_html(app, resources.children_props),
        scripts = scripts_html(app, resources),
        renderer = renderer_html()
    )
    result = Hooks.apply_index(app, result)

    validate_index("index", result,
        [
            "#react-entry-point" => r"id=\"react-entry-point\"",
            "#_dash_config" => r"id=\"_dash-config\"",
            "dash-renderer" => r"src=\"[^\"]*dash[-_]renderer[^\"]*\"",
            "new DashRenderer" => r"id=\"_dash-renderer",
        ]
    )
    return result
end
