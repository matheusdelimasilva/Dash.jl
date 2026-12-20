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

function metas_html(
    app::DashApp;
    page_meta::Vector{Vector{Pair{String, String}}} = Vector{Pair{String, String}}[]
)
    meta_tags = app.config.meta_tags
    has_ie_compat = any(meta_tags) do tag
        get(tag, "http-equiv", "") == "X-UA-Compatible"
    end
    has_charset = any(tag -> haskey(tag, "charset"), meta_tags)

    result = String[]
    for tag in page_meta
        push!(result, _format_meta_tag(tag; sanitize = true))
    end
    !has_ie_compat && push!(result, "<meta http-equiv=\"X-UA-Compatible\" content=\"IE=edge\">")
    !has_charset && push!(result, "<meta charset=\"UTF-8\">")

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

function config_html(app::DashApp)
    serve_locally = get_setting(app, :serve_locally)
    ui = get_devsetting(app, :ui)
    config = Dict{Symbol, Any}(
        :url_base_pathname => get_setting(app, :url_base_pathname),
        :requests_pathname_prefix => get_setting(app, :requests_pathname_prefix),
        :ui => ui,
        :props_check => get_devsetting(app, :props_check),
        :disable_version_check => dash_env(Bool, "disable_version_check", true),
        :show_undo_redo => get_setting(app, :show_undo_redo),
        :suppress_callback_exceptions => get_setting(app, :suppress_callback_exceptions),
        :update_title => get_setting(app, :update_title),
        :children_props => _metadata.children_props,
        :serve_locally => serve_locally,
        :dash_version => string(_metadata.dash["version"]),
        :python_version => "Julia $(VERSION)",
        :dash_version_url => "",
        :ddk_version => nothing,
        :plotly_version => _metadata.plotly_version,
        :plotly_cloud_installed => true,
        :validate_callbacks => ui,
        :csrf_token_name => "_csrf_token",
        :csrf_header_name => "X-CSRFToken",
        :stream => (enabled = false,)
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
        config = config_html(app),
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
