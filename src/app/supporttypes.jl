struct Wildcard
    type ::Symbol
end

JSON3.StructTypes.StructType(::Type{Wildcard}) = JSON3.RawType()

JSON3.rawbytes(wild::Wildcard) = string("[\"", wild.type, "\"]")

const MATCH = Wildcard(:MATCH)
const ALL = Wildcard(:ALL)
const ALLSMALLER = Wildcard(:ALLSMALLER)

is_wild(a::T) where {T<:Wildcard} = true
is_wild(a) = false

struct TraitInput end
struct TraitOutput end
struct TraitState end

const IdTypes = Union{String,NamedTuple}

struct Dependency{Trait, IdT<:IdTypes}
    id ::IdT
    property ::String
    allow_duplicate ::Bool
    allow_optional ::Bool
    partial_pattern ::Bool
end

function Dependency{TraitOutput}(
    id::T,
    property::AbstractString;
    allow_duplicate::Bool = false,
    partial_pattern::Bool = false
) where {T<:IdTypes}
    return Dependency{TraitOutput, T}(id, String(property), allow_duplicate, false, partial_pattern)
end

function Dependency{TraitInput}(
    id::T,
    property::AbstractString;
    allow_optional::Bool = false,
    partial_pattern::Bool = false
) where {T<:IdTypes}
    return Dependency{TraitInput, T}(id, String(property), false, allow_optional, partial_pattern)
end

function Dependency{TraitState}(
    id::T,
    property::AbstractString;
    allow_optional::Bool = false,
    partial_pattern::Bool = false
) where {T<:IdTypes}
    return Dependency{TraitState, T}(id, String(property), false, allow_optional, partial_pattern)
end

dep_id_string(dep::Dependency{Trait, String}) where {Trait} = dep.id
dep_id_string(dep::Dependency{Trait, <:NamedTuple}) where {Trait} = sorted_json(dep.id)

function dependency_tuple(dep::Dependency)
    id_str = dep_id_string(dep)
    if dep.allow_optional && dep.partial_pattern
        return (id = id_str, property = dep.property, allow_optional = true, partial = true)
    elseif dep.allow_optional
        return (id = id_str, property = dep.property, allow_optional = true)
    elseif dep.partial_pattern
        return (id = id_str, property = dep.property, partial = true)
    else
        return (id = id_str, property = dep.property)
    end
end

has_wildcard(::Dependency{Trait, String}) where {Trait} = false
has_wildcard(dep::Dependency{Trait, <:NamedTuple}) where {Trait} = any(is_wild, values(dep.id))

const Input = Dependency{TraitInput}
const State = Dependency{TraitState}
const Output = Dependency{TraitOutput}

JSON3.StructTypes.StructType(::Type{<:Dependency}) = JSON3.StructTypes.Struct()
# Keep the legacy `{id, property}` JSON shape; the renderer gets these flags from `dependency_tuple`.
JSON3.StructTypes.excludes(::Type{<:Dependency}) = (:allow_duplicate, :allow_optional, :partial_pattern)

"""
    Base.==(a::Dependency, b::Dependency)

We use "==" to denote two deps that refer to the same prop on
the same component. In the case of wildcard deps, this means
the same prop on *at least one* of the same components.
"""
function Base.:(==)(a::Dependency, b::Dependency)
    (a.property == b.property) && is_id_matches(a, b)
end

function Base.isequal(a::Dependency, b::Dependency)
    return a == b
end

#The regular unique works using Set and will not work correctly, because in our case "equal" dependencies have different hashes
#This implementation is not algorithmically efficient (O(n^2)), but it is quite suitable for checking the uniqueness of outputs
function check_unique(deps::Vector{<:Dependency})
    tmp = Dependency[]
    for dep in deps
        dep in tmp && return false
        push!(tmp, dep)
    end
    return true
end

is_id_matches(a::Dependency{Trait1, String}, b::Dependency{Trait2, String}) where {Trait1, Trait2} = a.id == b.id
is_id_matches(a::Dependency{Trait1, String}, b::Dependency{Trait2, <:NamedTuple}) where {Trait1, Trait2} = false
is_id_matches(a::Dependency{Trait1, <:NamedTuple}, b::Dependency{Trait2, String}) where {Trait1, Trait2} = false
function is_id_matches(a::Dependency{Trait1, <:NamedTuple}, b::Dependency{Trait2, <:NamedTuple}) where {Trait1, Trait2}
    a_keys = Set(keys(a.id))
    b_keys = Set(keys(b.id))
    partial = a.partial_pattern || b.partial_pattern
    keys_ok = partial ? (issubset(a_keys, b_keys) || issubset(b_keys, a_keys)) : (a_keys == b_keys)
    !keys_ok && return false

    common_keys = partial ? intersect(a_keys, b_keys) : a_keys
    for key in common_keys
        a_value = a.id[key]
        b_value = b.id[key]

        (a_value == b_value) && continue

        a_wild = is_wild(a_value)
        b_wild = is_wild(b_value)

        (!a_wild && !b_wild) && return false #Both not wild
        !(a_wild && b_wild) && continue #One wild, one not
        ((a_value == ALL) || (b_value == ALL)) && continue #at least one is ALL
        ((a_value == MATCH) || (b_value == MATCH)) && return false #one is MATCH and one is ALLSMALLER

    end
    return true
end


struct CallbackDeps
    output ::Vector{<:Output}
    input ::Vector{<:Input}
    state ::Vector{<:State}
    multi_out::Bool
    CallbackDeps(output, input, state, multi_out) = new(output, input, state, multi_out)
    CallbackDeps(output::Output, input, state = State[]) = new(output, input, state, false)
    CallbackDeps(output::Vector{<:Output}, input, state = State[]) = new(output, input, state, !isempty(output))
end

Base.convert(::Type{Vector{<:Output}}, v::Output{<:IdTypes}) = [v]
Base.convert(::Type{Vector{<:Input}}, v::Input{<:IdTypes}) = [v]
Base.convert(::Type{Vector{<:State}}, v::State{<:IdTypes}) = [v]

struct ClientsideFunction
    namespace ::String
    function_name ::String
end

JSON3.StructTypes.StructType(::Type{ClientsideFunction}) = JSON3.StructTypes.Struct()

const RunningSpec = NamedTuple{(:running, :runningOff), Tuple{Dict{String, Any}, Dict{String, Any}}}

"""
    AbstractBackgroundCallbackManager

Abstract supertype for background callback managers. Concrete implementations
(such as [`TaskBackgroundCallbackManager`](@ref), or future multi-process / worker
managers) manage job execution, progress updates, `set_props` side updates,
cancellation, and result caching.
"""
abstract type AbstractBackgroundCallbackManager end

struct BackgroundSpec
    interval::Int
    progress::Union{Nothing, Vector{Output}}
    progress_default::Union{Nothing, Dict{String, Any}}
    cancel::Union{Nothing, Vector{Input}}
    manager::Union{Nothing, AbstractBackgroundCallbackManager}
    cache_by::Union{Nothing, Vector{Any}}
    cache::Bool
    cache_args_to_ignore::Vector{Any}
    cache_ignore_triggered::Bool
end

struct BackgroundCallbackError <: Exception
    msg::String
    backtrace::String
    cause::Any
end
BackgroundCallbackError(msg::AbstractString) = BackgroundCallbackError(String(msg), "", nothing)

function Base.showerror(io::IO, ex::BackgroundCallbackError)
    print(io, "BackgroundCallbackError: ", ex.msg)
    if !isempty(ex.backtrace)
        print(io, "\n", ex.backtrace)
    end
end

struct StreamCallbackError <: Exception
    msg::String
end
Base.showerror(io::IO, ex::StreamCallbackError) = print(io, "StreamCallbackError: ", ex.msg)

struct WebSocketCallbackError <: Exception
    msg::String
end
Base.showerror(io::IO, ex::WebSocketCallbackError) = print(io, "WebSocketCallbackError: ", ex.msg)

struct WebsocketDisconnected <: Exception
    msg::String
end
WebsocketDisconnected() = WebsocketDisconnected("WebSocket connection is closed.")
Base.showerror(io::IO, ex::WebsocketDisconnected) = print(io, "WebsocketDisconnected: ", ex.msg)

struct PayloadDecompressionError <: Exception
    msg::String
end
Base.showerror(io::IO, ex::PayloadDecompressionError) = print(io, "PayloadDecompressionError: ", ex.msg)

# The request itself is wrong, so the server answers 400 instead of reporting an app error.
struct InvalidCallbackRequestError <: Exception
    msg::String
end
Base.showerror(io::IO, ex::InvalidCallbackRequestError) = print(io, "InvalidCallbackRequestError: ", ex.msg)

struct Callback
    func ::Union{Function, ClientsideFunction}
    dependencies ::CallbackDeps
    prevent_initial_call ::Bool
    running ::Union{Nothing, RunningSpec}
    on_error ::Any
    background ::Union{Nothing, BackgroundSpec}
    hidden ::Union{Nothing, Bool}
    websocket ::Bool
    persistent ::Bool
    stream ::Bool
    compress_payload ::Bool
    compress_threshold ::Int
    function Callback(
        func::Union{Function, ClientsideFunction},
        dependencies::CallbackDeps,
        prevent_initial_call::Bool;
        running::Union{Nothing, RunningSpec} = nothing,
        on_error = nothing,
        background::Union{Nothing, BackgroundSpec} = nothing,
        hidden::Union{Nothing, Bool} = nothing,
        websocket::Bool = false,
        persistent::Bool = false,
        stream::Bool = false,
        compress_payload::Bool = false,
        compress_threshold::Integer = 5_000,
    )
        return new(
            func,
            dependencies,
            prevent_initial_call,
            running,
            on_error,
            background,
            hidden,
            websocket,
            persistent,
            stream,
            compress_payload,
            Int(compress_threshold),
        )
    end
end

is_multi_out(cb::Callback) = cb.dependencies.multi_out == true
has_no_output(cb::Callback) = isempty(cb.dependencies.output)
is_background(cb::Callback) = !isnothing(cb.background)
is_stream(cb::Callback) = cb.stream
is_websocket(cb::Callback) = cb.websocket
is_hidden(cb::Callback) = cb.hidden === true
get_output(cb::Callback) = cb.dependencies.output
get_output(cb::Callback, i) = cb.dependencies.output[i]
first_output(cb::Callback) = isempty(cb.dependencies.output) ? nothing : first(cb.dependencies.output)

struct PreventUpdate <: Exception

end


struct NoUpdate
end

no_update() = NoUpdate()

const ExternalSrcType = Union{String, Dict{String, String}}
