using YAML

const LOCAL_RESOURCES_PATH = joinpath(ROOT_PATH, "resources")

"""
Folder with the bundled Dash front end. There is no other source to fall back to: an older
front end would start and then fail in confusing ways.
"""
function resources_root(root = LOCAL_RESOURCES_PATH)
    isfile(joinpath(root, "dash.yaml")) && return root
    error("The Dash.jl front-end files are missing: $(joinpath(root, "dash.yaml")) does not exist. " *
          "Reinstall Dash.jl, or restore the `resources` folder if you work from a checkout.")
end

function register_precompile_dependencies()
    isdir(ROOT_PATH) && include_dependency(ROOT_PATH)
    isdir(LOCAL_RESOURCES_PATH) && include_dependency(LOCAL_RESOURCES_PATH)
    return nothing
end

meta_path(name) = joinpath(resources_root(), "$(name).yaml")

function load_meta(name)
    path = meta_path(name)
    isfile(path) && include_dependency(path)
    return YAML.load_file(path)
end

deps_path(name) = joinpath(resources_root(), "$(name)_deps")

_normalize_path(::Nothing) = nothing
_normalize_path(v::AbstractString) = isempty(v) ? nothing : String(v)
function _normalize_path(v::AbstractVector)
    strs = String[String(x) for x in v if !isnothing(x) && !isempty(string(x))]
    return isempty(strs) ? nothing : strs
end

nothing_if_empty(v) = _normalize_path(v)

function _parse_async(v)
    isnothing(v) && return nothing
    v === false && return nothing
    v === true && return :eager
    s = lowercase(strip(string(v)))
    (isempty(s) || s == "false" || s == "none") && return nothing
    s == "lazy" && return :lazy
    return :eager
end

dash_dependency_resource(meta) = Resource(
        relative_package_path = _normalize_path(get(meta, "relative_package_path", nothing)),
        external_url = _normalize_path(get(meta, "external_url", nothing))
    )

function dash_module_resource(meta)
    dynamic_val = get(meta, "dynamic", nothing)
    async_val = haskey(meta, "async") ? _parse_async(meta["async"]) : nothing
    if !isnothing(dynamic_val) && !isnothing(async_val)
        if dynamic_val == true
            async_val = nothing
        else
            dynamic_val = nothing
        end
    end
    return Resource(
        relative_package_path = _normalize_path(get(meta, "relative_package_path", nothing)),
        external_url = _normalize_path(get(meta, "external_url", nothing)),
        dev_package_path = _normalize_path(get(meta, "dev_package_path", nothing)),
        dynamic = dynamic_val,
        type = Symbol(get(meta, "type", "js")),
        async = async_val
    )
end

function setup_renderer_resources()
    renderer_meta = _metadata.dash_renderer
    renderer_resource_path = deps_path("dash_renderer")
    renderer_version = string(renderer_meta["version"])
    DashBase.main_registry().dash_dependency = (
        dev = ResourcePkg(
            "dash_renderer",
            renderer_resource_path, version = renderer_version,
            dash_dependency_resource.(renderer_meta["js_dist_dependencies"]["dev"])
        ),
        prod = ResourcePkg(
            "dash_renderer",
            renderer_resource_path, version = renderer_version,
            dash_dependency_resource.(renderer_meta["js_dist_dependencies"]["prod"])
        )
    )
    renderer_renderer_meta = renderer_meta["deps"][1]
    DashBase.main_registry().dash_renderer = ResourcePkg(
        "dash_renderer",
        renderer_resource_path, version = renderer_version,
        dash_module_resource.(renderer_renderer_meta["resources"])
    )
end

const _DEFAULT_CHILDREN_PROPS = Dict{String, Dict{String, Vector{String}}}(
    "dash_core_components" => Dict{String, Vector{String}}(
        "Loading" => ["custom_spinner"],
        "Tab" => ["label"],
        "Clipboard" => ["copied_children"]
    ),
    "dash_html_components" => Dict{String, Vector{String}}(),
    "dash_table" => Dict{String, Vector{String}}()
)

function _extract_children_props(comp_metas)
    result = Dict{String, Dict{String, Vector{String}}}()
    for (ns, defaults) in _DEFAULT_CHILDREN_PROPS
        result[ns] = Dict{String, Vector{String}}(k => copy(v) for (k, v) in defaults)
    end
    for (pkg_name, meta) in comp_metas
        ns = string(get(meta, "name", pkg_name))
        ns_dict = get!(result, ns, Dict{String, Vector{String}}())
        if haskey(meta, "children_props") && meta["children_props"] isa AbstractDict
            for (cname, props) in meta["children_props"]
                ns_dict[string(cname)] = String[string(p) for p in props]
            end
        end
        if haskey(meta, "components")
            for cmeta in meta["components"]
                if haskey(cmeta, "children_props") && !isempty(cmeta["children_props"])
                    ns_dict[string(cmeta["name"])] = String[string(p) for p in cmeta["children_props"]]
                end
            end
        end
    end
    return result
end

function _extract_plotly_info(dash_meta)
    plotly_url = nothing
    plotly_version = nothing
    for dep in get(dash_meta, "deps", Any[])
        for res in get(dep, "resources", Any[])
            rel = string(get(res, "relative_package_path", ""))
            ext = string(get(res, "external_url", ""))
            if endswith(rel, "plotly.min.js") || occursin("plotly-", ext)
                !isempty(ext) && (plotly_url = ext)
                m = match(r"plotly-([0-9]+\.[0-9]+\.[0-9]+[^\s/]*?)\.min\.js", ext)
                if !isnothing(m)
                    plotly_version = String(m.captures[1])
                end
                break
            end
        end
        !isnothing(plotly_url) && break
    end
    return (plotly_version = plotly_version, plotlyjs_url = plotly_url)
end

function load_all_metadata()
    dash_meta = load_meta("dash")
    renderer_meta = load_meta("dash_renderer")
    full_components = Dict{Symbol, Any}()
    components = Dict{Symbol, Any}()
    for comp in dash_meta["embedded_components"]
        cmeta = load_meta(comp)
        full_components[Symbol(comp)] = cmeta
        components[Symbol(comp)] = filter(v->v.first!="components", cmeta)
    end
    children_props = _extract_children_props(full_components)
    plotly_info = _extract_plotly_info(dash_meta)
    return (
        dash = dash_meta,
        dash_renderer = renderer_meta,
        embedded_components = (;components...),
        children_props = children_props,
        plotly_version = plotly_info.plotly_version,
        plotlyjs_url = plotly_info.plotlyjs_url
    )
end

function setup_dash_resources()
    meta = _metadata.dash
    path = deps_path("dash")
    version = string(meta["version"])
    for dep in meta["deps"]
        DashBase.register_package(
            ResourcePkg(
                dep["namespace"],
                path,
                version = version,
                dash_module_resource.(dep["resources"])
            )
        )
    end
end
