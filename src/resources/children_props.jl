# Some components take other components in props besides `children`, such as the icon of a button.
# The renderer only converts the props it is told about, listed per component as paths:
#
#   "icon"            the prop holds a component, or an array of components
#   "loader.label"    inside an object
#   "items[].label"   in each object of an array
#   "slots{}"         in each value of an object
#
# Bundled packages carry their lists in the generated metadata. Other packages ship them in a
# `dash-metadata.json` next to their registered resources.

const ChildrenProps = Dict{String, Vector{String}}

const PACKAGE_METADATA_FILE = "dash-metadata.json"
const PACKAGE_METADATA_SCHEMA = 1

const _CHILDREN_PATH_SEGMENT = r"^([^.\[\]{}]+)((?:\[\]|\{\})*)$"

const _package_metadata_cache = Dict{String, Tuple{Float64, String, ChildrenProps}}()
const _package_metadata_lock = ReentrantLock()

_package_metadata_error(pkg::ResourcePkg, path, reason) = error(
    "Invalid $(PACKAGE_METADATA_FILE) in the component package `$(pkg.namespace)`: $(reason) (file: $(path))")

function _parse_package_metadata(pkg::ResourcePkg, path)
    fail(reason) = _package_metadata_error(pkg, path, reason)

    meta = try
        JSON3.read(read(path, String))
    catch e
        e isa InterruptException && rethrow()
        fail("it is not valid JSON.")
    end
    meta isa JSON3.Object || fail("expected a JSON object.")

    schema = get(meta, :schema_version, nothing)
    schema == PACKAGE_METADATA_SCHEMA || fail(
        "schema_version is $(something(schema, "missing")), but this version of Dash.jl reads $(PACKAGE_METADATA_SCHEMA).")

    namespace = get(meta, :namespace, nothing)
    namespace == pkg.namespace || fail("it describes the namespace `$(something(namespace, "missing"))`.")

    children_props = get(meta, :children_props, nothing)
    isnothing(children_props) && return ChildrenProps()
    children_props isa JSON3.Object || fail("children_props must be an object.")

    result = ChildrenProps()
    for (component, paths) in children_props
        paths isa JSON3.Array && all(p -> p isa AbstractString, paths) ||
            fail("children_props.$(component) must be an array of strings.")
        for p in paths
            all(s -> occursin(_CHILDREN_PATH_SEGMENT, s), split(p, '.')) ||
                fail("children_props.$(component) has an invalid path \"$(p)\".")
        end
        result[string(component)] = String[p for p in paths]
    end
    return result
end

"""
    package_children_props(pkg::ResourcePkg)

Component-valued props declared by a third-party package, or an empty list if it ships no
`dash-metadata.json`. The file is read again only when it changes.
"""
function package_children_props(pkg::ResourcePkg)
    path = joinpath(pkg.path, PACKAGE_METADATA_FILE)
    isfile(path) || return ChildrenProps()
    modified = mtime(path)
    return lock(_package_metadata_lock) do
        cached = get(_package_metadata_cache, path, nothing)
        if !isnothing(cached) && cached[1] == modified && cached[2] == pkg.namespace
            return cached[3]
        end
        result = _parse_package_metadata(pkg, path)
        _package_metadata_cache[path] = (modified, pkg.namespace, result)
        return result
    end
end

function namespace_children_props(registry::ResourcesRegistry, namespace::AbstractString)
    haskey(_metadata.children_props, namespace) && return _metadata.children_props[namespace]
    haskey(registry.components, namespace) || return ChildrenProps()
    return package_children_props(registry.components[namespace])
end

"""
    registry_children_props(registry::ResourcesRegistry)

Component-valued props of the bundled packages and of every package in `registry`, by namespace.
"""
function registry_children_props(registry::ResourcesRegistry)
    result = Dict{String, ChildrenProps}(_metadata.children_props)
    for namespace in keys(registry.components)
        haskey(result, namespace) && continue
        props = namespace_children_props(registry, namespace)
        isempty(props) || (result[namespace] = props)
    end
    return result
end
