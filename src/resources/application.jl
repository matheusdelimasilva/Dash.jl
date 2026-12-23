abstract type AppResource end

struct AppRelativeResource <: AppResource
    namespace ::String
    relative_path ::String
    version ::String
    ts ::Int64
end
struct AppExternalResource <: AppResource
    url ::String
end
struct AppCustomResource <: AppResource
    params ::Dict{String, String}
end
struct AppAssetResource <: AppResource
    path ::String
    ts ::Int64
end

struct NamespaceFiles
    base_path ::String
    files ::Set{String}
    NamespaceFiles(base_path) = new(base_path, Set{String}())
end

struct ApplicationResources
    files ::Dict{String, NamespaceFiles}
    css ::Vector{AppResource}
    js ::Vector{AppResource}
    favicon ::Union{Nothing, AppAssetResource}
    children_props ::Dict{String, ChildrenProps}
    ApplicationResources(files, css, js, favicon, children_props) = new(files, css, js, favicon, children_props)
end


const _EXTERNAL_PLOTLY_REGEX = r"(?:^|[/\-_.])plotly(?:[.\-_@0-9a-z]*)?\.js(?:[?#]|$)"i

_external_script_url(s::AbstractString) = String(s)
_external_script_url(d::AbstractDict) = string(get(d, "src", ""))

function _has_external_plotly(app::DashApp)
    for s in get_setting(app, :external_scripts)
        url = _external_script_url(s)
        occursin(_EXTERNAL_PLOTLY_REGEX, url) && return true
    end
    return false
end

function _is_bundled_plotly(resource::Resource)
    has_relative_path(resource) || return false
    return any(p -> endswith(p, "plotly.min.js"), get_relative_path(resource))
end

_is_core_dash_pkg(pkg::ResourcePkg) = pkg.namespace == "dash" || pkg.namespace == "plotly"

function ApplicationResources(app::DashApp, registry::ResourcesRegistry)
    css = AppResource[]
    js = AppResource[]
    favicon::Union{Nothing, AppResource} = nothing
    files = Dict{String, NamespaceFiles}()

    serve_locally = get_setting(app, :serve_locally)
    assets_external_path = get_setting(app, :assets_external_path)
    dev = get_devsetting(app, :serve_dev_bundles)
    eager_loading = get_setting(app, :eager_loading)
    skip_bundled_plotly = _has_external_plotly(app)

    append_pkg = function(pkg; skip_plotly = false)
        append!(css,
            _convert_resource_pkg(pkg, :css, dev = dev, serve_locally = serve_locally, eager_loading = eager_loading)
        )
        append!(js,
            _convert_resource_pkg(pkg, :js, dev = dev, serve_locally = serve_locally, eager_loading = eager_loading, skip_plotly = skip_plotly)
        )
    end

    asset_resource = serve_locally || isnothing(assets_external_path)  ?
                     (url, modified) -> AppAssetResource(url, modified) :
                     (url, modified) -> AppExternalResource(assets_external_path*url)

    append_pkg(get_dash_dependencies(registry, get_devsetting(app, :props_check)))

    append!(css,
        _convert_external.(get_setting(app, :external_stylesheets))
    )
    append!(css, _convert_external.(Hooks.resources(app, :css)))
    append!(js,
        _convert_external.(get_setting(app, :external_scripts))
    )
    append!(js, _convert_external.(Hooks.resources(app, :js)))

    if get_setting(app, :include_assets_files)
        walk_assets(app) do type, url, path, modified
            if type == :js
                push!(js, asset_resource(url, modified))
            elseif type == :css
                push!(css, asset_resource(url, modified))
            elseif type == :favicon
                favicon = AppAssetResource(url, modified)
            end
        end
    end

    component_pkgs = collect(get_componens_pkgs(registry))
    third_party_pkgs = filter(pkg -> !_is_core_dash_pkg(pkg), component_pkgs)
    core_dash_pkgs = filter(_is_core_dash_pkg, component_pkgs)

    # Load third-party component suites, then dash_renderer (which defines
    # window.dash_component_api), then Dash 4 core suites (dcc/html/dash_table/plotly).
    for pkg in third_party_pkgs
        append_pkg(pkg)
    end
    append_pkg(get_dash_renderer_pkg(registry))
    for pkg in core_dash_pkgs
        append_pkg(pkg; skip_plotly = skip_bundled_plotly)
    end

    fill_files(files, get_dash_dependencies(registry, get_devsetting(app, :props_check)), dev = dev, serve_locally = serve_locally)
    fill_files.(Ref(files), component_pkgs, dev = dev, serve_locally = serve_locally)
    fill_files(files, get_dash_renderer_pkg(registry), dev = dev, serve_locally = serve_locally)
    ApplicationResources(files, css, js, favicon, registry_children_props(registry))
end


function fill_files(dest::Dict{String, NamespaceFiles}, pkg::ResourcePkg; dev, serve_locally)
    !serve_locally && return

    namespace_files = get!(dest, pkg.namespace, NamespaceFiles(pkg.path))
    for resource in pkg.resources
        paths = if dev && has_dev_path(resource)
            get_dev_path(resource)
        elseif has_relative_path(resource)
            get_relative_path(resource)
        else
            nothing
        end
        isnothing(paths) && continue
        for path in paths
            push!(
                namespace_files.files,
                lstrip(path, ['/', '\\'])
            )
        end
    end
end

function walk_assets(callback, app::DashApp)
    assets_ignore = get_setting(app, :assets_ignore)
    assets_regex = Regex(assets_ignore)

    assets_filter = isempty(assets_ignore) ?
        (f) -> true :
        (f) -> !occursin(assets_regex, f)

    assets_path = get_assets_path(app)
    if get_setting(app, :include_assets_files) && isdir(assets_path)
        for (base, dirs, files) in walkdir(assets_path)
            if !isempty(files)
                relative = ""
                if base != assets_path
                    relative = join(
                            splitpath(
                                relpath(base, assets_path)
                            ), "/"
                        ) * "/"
                end
                for file in Iterators.filter(assets_filter, files)
                    isempty(relative) || assets_filter(relative * file) || continue
                    file_type::Symbol = endswith(file, ".js") ? :js :
                                (
                                    endswith(file, ".css") ? :css :
                                    (
                                        file == "favicon.ico" ? :favicon : :none
                                    )
                                )

                    if file_type != :none
                        full_path = joinpath(base, file)
                        callback(file_type,
                                relative*file,
                                full_path,
                                trunc(Int64, stat(full_path).mtime)
                                )
                    end
                end

            end


        end
    end
end

_convert_external(v::String) = AppExternalResource(v)
_convert_external(v::Dict{String, String}) = AppCustomResource(v)

function _convert_resource(resource::Resource; namespace, version, ts, dev, serve_locally)::Vector{AppResource}
    # Some development scripts (e.g. DCC prop validation) have no production bundle.
    if !has_relative_path(resource) && !has_external_url(resource) && has_dev_path(resource) && !(dev && serve_locally)
        return AppResource[]
    end
    if !serve_locally && has_external_url(resource)
        return AppExternalResource.(get_external_url(resource))
    end
    relative_path = dev && has_dev_path(resource) ?
                    get_dev_path(resource) :
                    (has_relative_path(resource) ? get_relative_path(resource) : nothing)
    if !isnothing(relative_path)
        return AppRelativeResource.(namespace, relative_path, version, ts)
    end
    if serve_locally
        #TODO Warning
        #FIXME Why warning? It's strange logic in python§
        return AppResource[]
    end
    error("$(resource) does not have a relative_package_path, absolute_path, or an external_url.")
end

function _convert_resource_pkg(pkg::ResourcePkg, type::Symbol; dev, serve_locally, eager_loading, skip_plotly = false)
    result = AppResource[]
    iterator = Iterators.filter(pkg.resources) do r
        get_type(r) == type && !isdynamic(r, eager_loading) && !(skip_plotly && _is_bundled_plotly(r))
    end
    ts = ispath(pkg.path) ? trunc(Int64, stat(pkg.path).mtime) : 0
    for resource in iterator
        append!(
            result,
            _convert_resource(
                    resource,
                    namespace = pkg.namespace,
                    version = pkg.version,
                    ts = ts,
                    dev = dev, serve_locally = serve_locally
                )
            )
    end
    return result
end
