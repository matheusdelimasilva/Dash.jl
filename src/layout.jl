# Walking a layout. Only `children` and the props a package declares as component-valued are
# visited (see resources/children_props.jl), so table rows and figures are never scanned.

const _CHILDREN_STEP = Union{String, Symbol}  # a key, `:items` or `:values`

struct LayoutWalker
    registry::ResourcesRegistry
    paths::Dict{Tuple{String, String}, Vector{Vector{_CHILDREN_STEP}}}
end
LayoutWalker(registry::ResourcesRegistry) = LayoutWalker(registry, Dict{Tuple{String, String}, Vector{Vector{_CHILDREN_STEP}}}())

function _children_steps(path::AbstractString)
    steps = _CHILDREN_STEP[]
    for segment in split(path, '.')
        m = match(_CHILDREN_PATH_SEGMENT, segment)
        isnothing(m) && error("Invalid component property path: \"$(path)\"")
        push!(steps, String(m[1]))
        for marker in eachmatch(r"\[\]|\{\}", m[2])
            push!(steps, marker.match == "[]" ? :items : :values)
        end
    end
    return steps
end

function _children_paths(walker::LayoutWalker, comp::Component)
    namespace, type = get_namespace(comp), DashBase.get_type(comp)
    return get!(walker.paths, (namespace, type)) do
        declared = get(namespace_children_props(walker.registry, namespace), type, String[])
        return [_children_steps(p) for p in declared if p != "children"]
    end
end

_layout_value(value::NamedTuple, key::String) = get(value, Symbol(key), nothing)
function _layout_value(value::AbstractDict, key::String)
    haskey(value, key) && return value[key]
    return get(value, Symbol(key), nothing)
end
_layout_value(::Union{Component, Remounted, AbstractArray, Tuple, AbstractString, Number, Nothing}, ::String) = nothing
_layout_value(value, key::String) = hasproperty(value, Symbol(key)) ? getproperty(value, Symbol(key)) : nothing

function _walk_steps(f, walker, value, steps, i)
    isnothing(value) && return false
    i > length(steps) && return _walk(f, walker, value)
    step = steps[i]
    if step isa String
        return _walk_steps(f, walker, _layout_value(value, step), steps, i + 1)
    elseif step === :items
        value isa Union{AbstractVector, Tuple} || return false
        return any(v -> _walk_steps(f, walker, v, steps, i + 1), value)
    else
        value isa Union{AbstractDict, NamedTuple} || return false
        return any(v -> _walk_steps(f, walker, v, steps, i + 1), values(value))
    end
end

_walk(f, walker, value) = false
_walk(f, walker, value::Remounted) = _walk(f, walker, value.component)
_walk(f, walker, value::Union{AbstractVector, Tuple}) = any(v -> _walk(f, walker, v), value)
function _walk(f, walker, comp::Component)
    f(comp) === true && return true
    props = DashBase.get_props(comp)
    _walk(f, walker, get(props, :children, nothing)) && return true
    for steps in _children_paths(walker, comp)
        _walk_steps(f, walker, get(props, Symbol(first(steps)), nothing), steps, 2) && return true
    end
    return false
end

"""
    walk_layout(f, layout; registry)

Call `f(component)` for each component in `layout`, parents first. Stops and returns `true` as
soon as `f` returns `true`; otherwise returns `false`.
"""
walk_layout(f, layout; registry::ResourcesRegistry = main_registry()) = _walk(f, LayoutWalker(registry), layout)

# Not every component has an `id` prop, and reading a missing prop is an error in DashBase.
_component_id(comp::Component) = get(DashBase.get_props(comp), :id, nothing)

_id_key(id::Union{NamedTuple, AbstractDict}) = dep_id_string(id)
_id_key(id) = string(id)

"""
    find_component(layout, id)

Return the component with the given `id`, or `nothing`. `layout` is a component or an array of
components, and `id` is a string or, for pattern-matching IDs, a `NamedTuple` or `Dict`.

Unlike `layout[id]`, this also finds components inside other component-valued props, such as the
label of a tab, and works when the layout has components without an `id` prop.

```julia
layout = html_div(dcc_tabs([dcc_tab(label = html_b("Sales", id = "sales-label"))]))
find_component(layout, "sales-label")
```
"""
function find_component(layout, id)
    key = _id_key(id)
    found = nothing
    walk_layout(layout) do comp
        comp_id = _component_id(comp)
        (isnothing(comp_id) || _id_key(comp_id) != key) && return false
        found = comp
        return true
    end
    return found
end

function _check_duplicate_ids(layout, registry::ResourcesRegistry)
    ids = Set{String}()
    walk_layout(layout; registry = registry) do comp
        id = _component_id(comp)
        isnothing(id) && return false
        key = _id_key(id)
        key in ids && error("Duplicate component id found in the initial layout: $(key)")
        push!(ids, key)
        return false
    end
    return nothing
end

validate_layout(layout::Component, registry::ResourcesRegistry = main_registry()) = _check_duplicate_ids(layout, registry)

function validate_layout(layout::Union{AbstractVector, Tuple}, registry::ResourcesRegistry = main_registry())
    all(item -> item isa Union{Component, AbstractString}, layout) ||
        error("Only strings and components are allowed in a vector layout.")
    return _check_duplicate_ids(layout, registry)
end

validate_layout(layout::Function, registry::ResourcesRegistry = main_registry()) = validate_layout(layout(), registry)

validate_layout(layout, registry::ResourcesRegistry = main_registry()) = error("The layout must be a component, vector of components, or a function which returns a component or vector of components.")
