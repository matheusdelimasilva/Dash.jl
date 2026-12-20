export Hooks, remount

"""
    Hooks

Global extension hooks, the Julia counterpart of Python Dash's `dash.hooks`.

Hooks are registered globally (before or after creating an app) and are applied to every
app when its handler is built (`make_handler` / `run_server`). Building a handler twice
never duplicates anything: layout, index, script and stylesheet hooks are read from a
snapshot taken at build time, and setup and callback hooks run only once per app.

Ordering: hooks run by descending `priority`. A hook registered without `priority` gets
the lowest priority so far minus one, so registration order is execution order. At most
one `final = true` hook per kind may exist, and it always runs last.

# Examples
```julia
Dash.Hooks.layout(priority = 1) do layout
    html_div([layout, html_footer("x")])
end

Dash.Hooks.route(name = "ping") do request
    "pong"
end

Dash.Hooks.index() do html
    replace(html, "<head>" => "<head><!-- hooked -->")
end

Dash.Hooks.callback(Output("out", "children"), Input("in", "value")) do value
    value
end
```
"""
module Hooks

import ..DashApp, ..callback!, ..get_setting, ..HTTP

export HookError

"""
    HookError(msg)

Raised when a hook is registered incorrectly, for example a second `final` hook.
"""
struct HookError <: Exception
    msg::String
end
Base.showerror(io::IO, e::HookError) = print(io, "HookError: ", e.msg)

struct Hook
    id::Int
    func::Any
    priority::Int
    final::Bool
    data::Any
end

struct ClientsideEntry
    id::Int
    func::Any
    args::Tuple
    kwargs::Any
end

mutable struct Registry
    ns::Dict{Symbol, Vector{Hook}}
    finals::Dict{Symbol, Hook}
    js::Vector{Any}
    css::Vector{Any}
    clientside::Vector{ClientsideEntry}
    devtools::Vector{Any}
    next_id::Int
    Registry() = new(Dict{Symbol, Vector{Hook}}(), Dict{Symbol, Hook}(), Any[], Any[], ClientsideEntry[], Any[], 1)
end

const _REGISTRY = Registry()
const _LOCK = ReentrantLock()

_next_id!(r::Registry) = (id = r.next_id; r.next_id += 1; id)

"""
    Hooks.clear!()

Remove every registered hook. Meant for tests; apps that already applied hooks keep what
they registered (callbacks, installed error handler) until their handler is rebuilt.
"""
function clear!()
    lock(_LOCK) do
        empty!(_REGISTRY.ns)
        empty!(_REGISTRY.finals)
        empty!(_REGISTRY.js)
        empty!(_REGISTRY.css)
        empty!(_REGISTRY.clientside)
        empty!(_REGISTRY.devtools)
    end
    return nothing
end

function _add_hook!(kind::Symbol, func; priority = nothing, final::Bool = false, data = nothing)
    lock(_LOCK) do
        r = _REGISTRY
        if final
            haskey(r.finals, kind) && throw(HookError("Final hook already present for `$(kind)`"))
            r.finals[kind] = Hook(_next_id!(r), func, 0, true, data)
            return func
        end
        hooks = get!(r.ns, kind, Hook[])
        # Mirror Python: `priority or 0`; without a priority, go right after the last hook.
        p = (isnothing(priority) || priority == 0) ? 0 : Int(priority)
        if p == 0 && !isempty(hooks)
            p = minimum(h.priority for h in hooks) - 1
        end
        push!(hooks, Hook(_next_id!(r), func, p, false, data))
        r.ns[kind] = sort(hooks; by = h -> h.priority, rev = true, alg = MergeSort)
        return func
    end
end

function _hooks_of(r::Registry, kind::Symbol)
    result = copy(get(r.ns, kind, Hook[]))
    haskey(r.finals, kind) && push!(result, r.finals[kind])
    return result
end

"""
    Hooks.get_hooks(kind::Symbol) -> Vector

Registered hooks of a kind (`:setup`, `:layout`, `:routes`, `:error`, `:callback`, `:index`)
in execution order, `final` hook last.
"""
get_hooks(kind::Symbol) = lock(() -> _hooks_of(_REGISTRY, kind), _LOCK)

# ---------------------------------------------------------------------------
# Registration API
# ---------------------------------------------------------------------------

"""
    Hooks.layout(f; priority = nothing, final = false)

Register a layout hook. `f(layout)` receives the resolved layout (a component or a vector;
function layouts are called first) and returns the new layout.

```julia
Dash.Hooks.layout() do layout
    html_div([layout, html_footer("x")])
end
```
"""
layout(f::Function; priority = nothing, final::Bool = false) = _add_hook!(:layout, f; priority, final)

"""
    Hooks.setup(f; priority = nothing, final = false)

Register `f(app)` to run once per app, when its handler is first built.
"""
setup(f::Function; priority = nothing, final::Bool = false) = _add_hook!(:setup, f; priority, final)

"""
    Hooks.route(f; name = nothing, methods = ["GET"], prefix = true, priority = nothing, final = false)

Add an HTTP route to every app. `f` is called as `f(request)` (or `f(request, app)` when it
accepts two arguments); dynamic segments such as `name = "items/<id>"` are passed as keyword
arguments. It may return an `HTTP.Response`, a `String` (served as `text/html`),
`nothing` (204) or any JSON-serializable value (served as `application/json`).

`name` defaults to the function name and must be given for anonymous functions.
`prefix = true` mounts under the app's `routes_pathname_prefix`, `prefix = false` uses `name`
as an absolute path, and a `String` prefix replaces `routes_pathname_prefix`.
"""
function route(f::Function; name = nothing, methods = ["GET"], prefix = true, priority = nothing, final::Bool = false)
    route_name = isnothing(name) ? String(nameof(f)) : String(name)
    if isnothing(name) && startswith(route_name, "#")
        throw(HookError("`Hooks.route` needs a `name` for anonymous functions"))
    end
    method_list = methods isa AbstractString ? [uppercase(String(methods))] : [uppercase(String(m)) for m in methods]
    isempty(method_list) && throw(HookError("`Hooks.route` needs at least one HTTP method"))
    prefix isa Union{Bool, AbstractString} || throw(HookError("`prefix` must be a Bool or a String"))
    data = (name = route_name, methods = method_list, prefix = prefix isa AbstractString ? String(prefix) : prefix)
    return _add_hook!(:routes, f; priority, final, data)
end

"""
    Hooks.error(f; priority = nothing, final = false)

Register an error handler `f(err)`. When `app.on_error` is `nothing`, every error hook is
called for callback errors (in order) and the last non-`nothing` result is the fallback value.
"""
error(f::Function; priority = nothing, final::Bool = false) = _add_hook!(:error, f; priority, final)

"""
    Hooks.index(f; priority = nothing, final = false)

Register `f(index_html::String) -> String` to transform the final index page.
"""
index(f::Function; priority = nothing, final::Bool = false) = _add_hook!(:index, f; priority, final)

"""
    Hooks.callback(f, deps...; priority = nothing, final = false, kwargs...)

Register a callback on every app. `deps` and `kwargs` are what `callback!(f, app, deps...; kwargs...)`
accepts.

```julia
Dash.Hooks.callback(Output("out", "children"), Input("in", "value")) do value
    value
end
```
"""
function callback(f::Function, deps...; priority = nothing, final::Bool = false, kwargs...)
    return _add_hook!(:callback, f; priority, final, data = (collect(Any, deps), Dict{Symbol, Any}(kwargs)))
end

"""
    Hooks.clientside_callback(clientside_function, deps...; kwargs...)

Register a clientside callback on every app. `clientside_function` is a JavaScript string or a
`ClientsideFunction`, as in `callback!`.
"""
function clientside_callback(clientside_function, deps...; kwargs...)
    lock(_LOCK) do
        push!(_REGISTRY.clientside, ClientsideEntry(_next_id!(_REGISTRY), clientside_function, deps, Dict{Symbol, Any}(kwargs)))
    end
    return nothing
end

_normalize_resources(r::AbstractString) = Any[String(r)]
_normalize_resources(r::AbstractDict) = Any[Dict{String, String}(string(k) => string(v) for (k, v) in r)]
_normalize_resources(r::NamedTuple) = _normalize_resources(Dict(string(k) => string(v) for (k, v) in pairs(r)))
function _normalize_resources(r)
    result = Any[]
    for item in r
        append!(result, _normalize_resources(item))
    end
    return result
end

"""
    Hooks.script(resources)

Add scripts to every app's index page. `resources` is a URL `String`, a `Dict` of `<script>`
attributes (with `"src"`), or a vector of those (the same shapes as `external_scripts`).
"""
function script(resources)
    lock(() -> append!(_REGISTRY.js, _normalize_resources(resources)), _LOCK)
    return nothing
end

"""
    Hooks.stylesheet(resources)

Add stylesheets to every app's index page. Same shapes as `external_stylesheets`.
"""
function stylesheet(resources)
    lock(() -> append!(_REGISTRY.css, _normalize_resources(resources)), _LOCK)
    return nothing
end

"""
    Hooks.devtool(namespace, component_type; props = Dict(), position = "right")

Add a component to the dev tools UI (only sent when the dev tools UI is enabled). `props` may
be a function, called without arguments each time the index page is built.
"""
function devtool(namespace, component_type; props = Dict{String, Any}(), position = "right")
    position in ("left", "right") || throw(HookError("`position` must be \"left\" or \"right\""))
    lock(_LOCK) do
        push!(_REGISTRY.devtools, (namespace = String(namespace), type = String(component_type), props = props, position = String(position)))
    end
    return nothing
end

# ---------------------------------------------------------------------------
# Per-app state and application
# ---------------------------------------------------------------------------

"""Immutable copy of the registry taken when a handler is built."""
struct Snapshot
    hooks::Dict{Symbol, Vector{Hook}}
    js::Vector{Any}
    css::Vector{Any}
    clientside::Vector{ClientsideEntry}
    devtools::Vector{Any}
end

function _snapshot()
    lock(_LOCK) do
        r = _REGISTRY
        kinds = union(keys(r.ns), keys(r.finals))
        return Snapshot(
            Dict{Symbol, Vector{Hook}}(k => _hooks_of(r, k) for k in kinds),
            copy(r.js), copy(r.css), copy(r.clientside), copy(r.devtools),
        )
    end
end

mutable struct AppHooks
    snapshot::Snapshot
    setup_done::Set{Int}
    callbacks_done::Set{Int}
    installed_on_error::Union{Nothing, Function}
end

_app_hooks(app::DashApp) = getfield(app, :hooks)
_snapshot_of(app::DashApp) = (ah = _app_hooks(app); isnothing(ah) ? nothing : ah.snapshot)
_hooks_for(app::DashApp, kind::Symbol) = (s = _snapshot_of(app); isnothing(s) ? Hook[] : get(s.hooks, kind, Hook[]))

"""
    Hooks.apply!(app)

Apply the globally registered hooks to `app`: runs setup hooks and registers callback hooks
(each once per app), installs the error fallback and takes the snapshot used by the layout,
index, route, script and stylesheet hooks. Safe to call repeatedly; `make_handler` calls it.
"""
function apply!(app::DashApp)
    ah = _app_hooks(app)
    if isnothing(ah)
        ah = AppHooks(Snapshot(Dict{Symbol, Vector{Hook}}(), Any[], Any[], ClientsideEntry[], Any[]),
                      Set{Int}(), Set{Int}(), nothing)
        setfield!(app, :hooks, ah)
    end

    for hook in get_hooks(:setup)
        hook.id in ah.setup_done && continue
        push!(ah.setup_done, hook.id)
        hook.func(app)
    end

    # Taken after setup hooks so hooks they register are honoured, as Python reads hooks lazily.
    snap = _snapshot()
    ah.snapshot = snap

    for hook in get(snap.hooks, :callback, Hook[])
        hook.id in ah.callbacks_done && continue
        push!(ah.callbacks_done, hook.id)
        deps, kwargs = hook.data
        callback!(hook.func, app, deps...; kwargs...)
    end
    for entry in snap.clientside
        entry.id in ah.callbacks_done && continue
        push!(ah.callbacks_done, entry.id)
        callback!(entry.func, app, entry.args...; entry.kwargs...)
    end

    _install_error_hooks!(app, ah)
    return app
end

function _install_error_hooks!(app::DashApp, ah::AppHooks)
    current = getfield(app, :on_error)
    # Only ever replace `nothing` or the fallback installed by an earlier build.
    (isnothing(current) || current === ah.installed_on_error) || return nothing
    hooks = get(ah.snapshot.hooks, :error, Hook[])
    if isempty(hooks)
        setfield!(app, :on_error, nothing)
        ah.installed_on_error = nothing
        return nothing
    end
    funcs = Any[h.func for h in hooks]
    handler = function (err)
        result = nothing
        for f in funcs
            r = f(err)
            isnothing(r) || (result = r)
        end
        return result
    end
    setfield!(app, :on_error, handler)
    ah.installed_on_error = handler
    return nothing
end

"""
    Hooks.apply_layout(app, layout)

Run the layout hooks over `layout`. Function layouts are called first. Without layout hooks
the layout is returned untouched.
"""
function apply_layout(app::DashApp, layout)
    hooks = _hooks_for(app, :layout)
    isempty(hooks) && return layout
    result = layout isa Function ? layout() : layout
    for hook in hooks
        result = hook.func(result)
    end
    return result
end

"""Run the index hooks over the final index HTML."""
function apply_index(app::DashApp, html::AbstractString)
    result = String(html)
    for hook in _hooks_for(app, :index)
        result = String(hook.func(result))
    end
    return result
end

"""Resources contributed by `Hooks.script`/`Hooks.stylesheet` for `app` (`:js` or `:css`)."""
function resources(app::DashApp, kind::Symbol)
    s = _snapshot_of(app)
    isnothing(s) && return Any[]
    return kind === :js ? s.js : s.css
end

"""Dev tools entries (`Hooks.devtool`) ready to be serialized into the page config."""
function devtools_config(app::DashApp)
    s = _snapshot_of(app)
    isnothing(s) && return Any[]
    return Any[
        (namespace = d.namespace, type = d.type, props = d.props isa Function ? d.props() : d.props, position = d.position)
        for d in s.devtools
    ]
end

"""Route hooks as `(path, methods, func)` tuples for `app`."""
function route_specs(app::DashApp)
    routes_prefix = get_setting(app, :routes_pathname_prefix)
    result = NamedTuple{(:path, :methods, :func), Tuple{String, Vector{String}, Any}}[]
    for hook in _hooks_for(app, :routes)
        d = hook.data
        name = String(d.name)
        path = if d.prefix === false
            startswith(name, "/") ? name : "/" * name
        else
            p = d.prefix === true ? routes_prefix : d.prefix
            string(p, lstrip(name, '/'))
        end
        push!(result, (path = path, methods = d.methods, func = hook.func))
    end
    return result
end

end # module Hooks

# ---------------------------------------------------------------------------
# remount
# ---------------------------------------------------------------------------

"""
    Remounted

A component marked by [`remount`](@ref). Serializes as the component's JSON plus the private
`_dashprivate_remount` marker that the renderer (`DashWrapper`) reads.
"""
struct Remounted
    component::Component
    key::Union{Nothing, String}
end

function Base.getproperty(r::Remounted, name::Symbol)
    name === :component && return getfield(r, :component)
    name === :key && return getfield(r, :key)
    return getproperty(getfield(r, :component), name)
end

function _remount_marker(r::Remounted)
    k = getfield(r, :key)
    # The renderer only tests the marker for truthiness, so an empty key still has to be truthy.
    return (isnothing(k) || isempty(k)) ? true : k
end

JSON3.StructTypes.StructType(::Type{Remounted}) = JSON3.StructTypes.CustomStruct()
function JSON3.StructTypes.lower(r::Remounted)
    c = getfield(r, :component)
    return (
        type = get_type(c),
        namespace = get_namespace(c),
        props = DashBase.get_props(c),
        _dashprivate_remount = _remount_marker(r),
    )
end

"""
    remount(component; key = nothing)

Force the renderer to unmount the component currently rendered at this position and mount a
fresh one, instead of reconciling it in place (which keeps internal component state). Return it
from a callback, or nest it in `children`:

```julia
callback!(app, Output("box", "children"), Input("btn", "n_clicks")) do n
    remount(dcc_dropdown(id = "d", options = ["a", "b"]))
end
```

This is the opt-in equivalent of returning the component with a different `id`. The wire
format is the component JSON plus a top-level `_dashprivate_remount` marker, as in Python Dash
4.5. The renderer only checks the marker for truthiness; `key` (when given) is sent as the
marker value, so it identifies the remount in the payload but does not change renderer behaviour.
"""
function remount(component::Component; key = nothing)
    return Remounted(component, isnothing(key) ? nothing : string(key))
end
remount(r::Remounted; key = getfield(r, :key)) = Remounted(getfield(r, :component), isnothing(key) ? nothing : string(key))
function remount(other; key = nothing)
    throw(ArgumentError("remount() expects a Dash component, got $(typeof(other))."))
end
