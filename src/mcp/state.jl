# Per-app MCP state, configuration, registries, errors, and utility helpers.

const MCP_PROTOCOL_VERSION = "2025-11-25"

struct _MCPUnset end
const _MCP_UNSET = _MCPUnset()

# ---------------------------------------------------------------------------
# MCP error types (JSON-RPC 2.0 error codes)
# ---------------------------------------------------------------------------

abstract type AbstractMCPError <: Exception end

struct MCPError <: AbstractMCPError
    code::Int
    message::String
end
MCPError(message::AbstractString) = MCPError(-32603, String(message))
Base.showerror(io::IO, e::MCPError) = print(io, e.message)

struct MCPToolNotFoundError <: AbstractMCPError
    code::Int
    message::String
    MCPToolNotFoundError(message::AbstractString) = new(-32601, String(message))
end
Base.showerror(io::IO, e::MCPToolNotFoundError) = print(io, e.message)

struct MCPInvalidParamsError <: AbstractMCPError
    code::Int
    message::String
    MCPInvalidParamsError(message::AbstractString) = new(-32602, String(message))
end
Base.showerror(io::IO, e::MCPInvalidParamsError) = print(io, e.message)

struct MCPCallbackExecutionError <: AbstractMCPError
    code::Int
    message::String
    MCPCallbackExecutionError(message::AbstractString) = new(-32603, String(message))
end
Base.showerror(io::IO, e::MCPCallbackExecutionError) = print(io, e.message)

# ---------------------------------------------------------------------------
# Configuration & registries
# ---------------------------------------------------------------------------

mutable struct MCPConfig
    include_layout::Bool
    include_callbacks::Bool
    include_clientside_callbacks::Bool
    include_pages::Bool
    expose_callback_docstrings::Bool
    cache_by::Vector{Any}
    cache_maxsize::Union{Nothing, Int}
    allowed_origins::Vector{String}
end

function MCPConfig()
    return MCPConfig(true, true, true, true, false, Any[], 128, String[])
end

struct MCPCallbackSetting
    enabled::Union{Nothing, Bool}
    name::Union{Nothing, String}
    description::Union{Nothing, String}
    expose_docstring::Union{Nothing, Bool}
end

struct MCPFunctionTool
    name::String
    func::Function
    description::Union{Nothing, String}
    expose_docstring::Union{Nothing, Bool}
    input_schema::Union{Nothing, Dict{String, Any}}
    output_schema::Union{Nothing, Dict{String, Any}}
end

struct MCPPromptEntry
    name::String
    func::Function
    description::Union{Nothing, String}
    arguments::Vector{Dict{String, Any}}
end

function _mcp_default_session_id()
    return bytes2hex(SHA.sha256("dash-mcp-$(getpid())"))[1:32]
end

function _mcp_random_secret()
    return bytes2hex(SHA.sha256(string(UUIDs.uuid4(), "-", time_ns())))
end

mutable struct MCPAppState
    enabled::Bool
    path::String
    session_id::String
    session_provider::Union{Nothing, Function}
    signing_secret::String
    config::MCPConfig
    callback_settings::Dict{Symbol, MCPCallbackSetting}
    function_tools::OrderedDict{String, MCPFunctionTool}
    prompts::OrderedDict{String, MCPPromptEntry}
    callback_maps::OrderedDict{String, Any}
    lock::ReentrantLock
    function MCPAppState()
        return new(
            false,
            "_mcp",
            _mcp_default_session_id(),
            nothing,
            _mcp_random_secret(),
            MCPConfig(),
            Dict{Symbol, MCPCallbackSetting}(),
            OrderedDict{String, MCPFunctionTool}(),
            OrderedDict{String, MCPPromptEntry}(),
            OrderedDict{String, Any}(),
            ReentrantLock(),
        )
    end
end

const _APP_MCP_STATES = WeakKeyDict{DashApp, MCPAppState}()
const _APP_MCP_STATES_LOCK = ReentrantLock()

function _get_mcp_state(app::DashApp)::Union{Nothing, MCPAppState}
    return lock(_APP_MCP_STATES_LOCK) do
        get(_APP_MCP_STATES, app, nothing)
    end
end

function _get_or_create_mcp_state!(app::DashApp)::MCPAppState
    return lock(_APP_MCP_STATES_LOCK) do
        get!(MCPAppState, _APP_MCP_STATES, app)
    end
end

function _mcp_invalidate_cache!(state::MCPAppState)
    lock(state.lock) do
        empty!(state.callback_maps)
    end
    return nothing
end

# ---------------------------------------------------------------------------
# Utilities
# ---------------------------------------------------------------------------

function _mcp_utc_iso8601(ts::Real = time())::String
    secs = floor(Int64, ts)
    days = fld(secs, 86400)
    rem = mod(secs, 86400)
    hour = div(rem, 3600)
    rem = mod(rem, 3600)
    minute = div(rem, 60)
    second = mod(rem, 60)

    # Civil date from days since 1970-01-01 (Howard Hinnant's algorithm)
    z = days + 719468
    era = fld(z, 146097)
    doe = z - era * 146097
    yoe = div(doe - div(doe, 1460) + div(doe, 36524) - div(doe, 146096), 365)
    y = yoe + era * 400
    doy = doe - (365 * yoe + div(yoe, 4) - div(yoe, 100))
    mp = div(5 * doy + 2, 153)
    d = doy - div(153 * mp + 2, 5) + 1
    m = mp + (mp < 10 ? 3 : -9)
    y += (m <= 2 ? 1 : 0)

    return string(
        lpad(y, 4, '0'), '-', lpad(m, 2, '0'), '-', lpad(d, 2, '0'),
        'T',
        lpad(hour, 2, '0'), ':', lpad(minute, 2, '0'), ':', lpad(second, 2, '0'),
        'Z'
    )
end

_mcp_plain_json(x::JSON3.Object) = Dict{String, Any}(string(k) => _mcp_plain_json(v) for (k, v) in pairs(x))
_mcp_plain_json(x::JSON3.Array) = Any[_mcp_plain_json(v) for v in x]
_mcp_plain_json(x::AbstractDict) = Dict{String, Any}(string(k) => _mcp_plain_json(v) for (k, v) in x)
_mcp_plain_json(x::AbstractVector) = Any[_mcp_plain_json(v) for v in x]
_mcp_plain_json(x::Tuple) = Any[_mcp_plain_json(v) for v in x]
_mcp_plain_json(x) = x

function _mcp_roundtrip_json(value)
    return _mcp_plain_json(JSON3.read(JSON3.write(value)))
end

function _mcp_normalize_path(path::Union{Nothing, AbstractString})
    raw = isnothing(path) ? dash_env("mcp_path", "_mcp") : String(path)
    normalized = String(lstrip(strip(raw), '/'))
    isempty(normalized) && error("MCP endpoint path cannot be empty.")
    return normalized
end

function _mcp_resolve_callback_key(app::DashApp, target)::Symbol
    if target isa Symbol
        return target
    elseif target isa Output
        return Symbol(dependency_string(target))
    elseif target isa AbstractVector{<:Output}
        return Symbol(output_string(CallbackDeps(target, Input[], State[], length(target) > 1)))
    elseif target isa AbstractString
        s = String(target)
        sym = Symbol(s)
        haskey(app.callbacks, sym) && return sym
        # Allow bare component ID when a single callback targets it (e.g. "out" -> Symbol("out.children")).
        matches = Symbol[]
        for (cb_id, cb) in app.callbacks
            if any(o -> dep_id_string(o) == s, cb.dependencies.output)
                push!(matches, cb_id)
            end
        end
        if length(matches) == 1
            return matches[1]
        end
        return sym
    else
        throw(ArgumentError("Unsupported MCP callback target type: $(typeof(target))"))
    end
end

# ---------------------------------------------------------------------------
# Public configuration & registration API
# ---------------------------------------------------------------------------

"""
    configure_mcp!(app::DashApp;
        include_layout = nothing,
        include_callbacks = nothing,
        include_clientside_callbacks = nothing,
        include_pages = nothing,
        expose_callback_docstrings = nothing,
        cache_by = nothing,
        cache_maxsize = _MCP_UNSET,
        allowed_origins = nothing)

Configure which content `app`'s MCP server exposes. Only explicitly passed keyword arguments
are updated; omitted options keep their current values.

`allowed_origins` lists the web origins, besides `localhost`, whose pages may call the endpoint,
for example `["https://tools.example.com"]`. A `:*` suffix matches any port and `"*"` allows every
origin. Clients that are not browsers send no `Origin` header and are not affected.
"""
function configure_mcp!(
    app::DashApp;
    include_layout::Union{Nothing, Bool} = nothing,
    include_callbacks::Union{Nothing, Bool} = nothing,
    include_clientside_callbacks::Union{Nothing, Bool} = nothing,
    include_pages::Union{Nothing, Bool} = nothing,
    expose_callback_docstrings::Union{Nothing, Bool} = nothing,
    cache_by = nothing,
    cache_maxsize = _MCP_UNSET,
    allowed_origins::Union{Nothing, AbstractVector{<:AbstractString}} = nothing,
)
    has_context(_callback_context_storage) &&
        error("MCP server can't be configured within a callback")

    state = _get_or_create_mcp_state!(app)
    lock(state.lock) do
        cfg = state.config
        !isnothing(include_layout) && (cfg.include_layout = include_layout)
        !isnothing(include_callbacks) && (cfg.include_callbacks = include_callbacks)
        !isnothing(include_clientside_callbacks) && (cfg.include_clientside_callbacks = include_clientside_callbacks)
        !isnothing(include_pages) && (cfg.include_pages = include_pages)
        !isnothing(expose_callback_docstrings) && (cfg.expose_callback_docstrings = expose_callback_docstrings)
        if !isnothing(cache_by)
            fns = if cache_by isa AbstractVector || cache_by isa Tuple
                collect(Any, cache_by)
            else
                Any[cache_by]
            end
            for f in fns
                isempty(methods(f)) && throw(ArgumentError("`cache_by` entries must be callable zero-argument functions."))
            end
            cfg.cache_by = fns
        end
        if !(cache_maxsize isa _MCPUnset)
            cfg.cache_maxsize = isnothing(cache_maxsize) ? nothing : Int(cache_maxsize)
        end
        !isnothing(allowed_origins) && (cfg.allowed_origins = String[String(o) for o in allowed_origins])
        empty!(state.callback_maps)
    end
    return app
end

"""
    mcp_tool!(app::DashApp, target;
        enabled = true,
        name = nothing,
        description = nothing,
        expose_docstring = nothing)

Configure MCP exposure for a specific Dash callback on `app`. `target` may be a callback
output key (`Symbol` or `String`, e.g. `"out.children"` or `"..a.children...b.children.."`),
an `Output`, a `Vector{<:Output}`, or a unique output component ID string.

Use `enabled = false` to opt a callback out when `include_callbacks = true`, or
`enabled = true` to opt a callback in when `include_callbacks = false`.
"""
function mcp_tool!(
    app::DashApp,
    target::Union{Symbol, AbstractString, Output, AbstractVector{<:Output}};
    enabled::Union{Nothing, Bool} = true,
    name::Union{Nothing, AbstractString} = nothing,
    description::Union{Nothing, AbstractString} = nothing,
    expose_docstring::Union{Nothing, Bool} = nothing,
)
    state = _get_or_create_mcp_state!(app)
    cb_key = _mcp_resolve_callback_key(app, target)
    lock(state.lock) do
        existing = get(state.callback_settings, cb_key, nothing)
        merged = MCPCallbackSetting(
            isnothing(enabled) ? (isnothing(existing) ? nothing : existing.enabled) : enabled,
            isnothing(name) ? (isnothing(existing) ? nothing : existing.name) : String(name),
            isnothing(description) ? (isnothing(existing) ? nothing : existing.description) : String(description),
            isnothing(expose_docstring) ? (isnothing(existing) ? nothing : existing.expose_docstring) : expose_docstring,
        )
        state.callback_settings[cb_key] = merged
        empty!(state.callback_maps)
    end
    return cb_key
end

"""
    mcp_tool!(func::Function, app::DashApp[, name];
        description = nothing,
        expose_docstring = nothing,
        input_schema = nothing,
        output_schema = nothing)

Register a plain Julia function as an MCP tool on `app` (the Julia counterpart of Python
Dash's `@mcp_enabled` decorator). Supports `do`-block syntax when `name` is provided.
"""
function mcp_tool!(
    func::Function,
    app::DashApp,
    name::Union{Nothing, AbstractString} = nothing;
    description::Union{Nothing, AbstractString} = nothing,
    expose_docstring::Union{Nothing, Bool} = nothing,
    input_schema::Union{Nothing, AbstractDict} = nothing,
    output_schema::Union{Nothing, AbstractDict} = nothing,
)
    raw_name = isnothing(name) ? String(nameof(func)) : String(name)
    if isnothing(name) && startswith(raw_name, "#")
        throw(ArgumentError("`mcp_tool!` requires an explicit `name` for anonymous functions"))
    end
    state = _get_or_create_mcp_state!(app)
    in_schema = isnothing(input_schema) ? nothing : _mcp_plain_json(input_schema)
    out_schema = isnothing(output_schema) ? nothing : _mcp_plain_json(output_schema)
    entry = MCPFunctionTool(
        raw_name,
        func,
        isnothing(description) ? nothing : String(description),
        expose_docstring,
        in_schema,
        out_schema,
    )
    lock(state.lock) do
        state.function_tools[raw_name] = entry
    end
    return func
end

"""
    mcp_prompt!(func::Function, app::DashApp, name::AbstractString;
        description = nothing,
        arguments = nothing)

Register an MCP prompt on `app`. `func` receives the prompt arguments and returns either a
`String`, a vector of MCP message dicts (`role` / `content`), or a dict with `"messages"`.
"""
function mcp_prompt!(
    func::Function,
    app::DashApp,
    name::AbstractString;
    description::Union{Nothing, AbstractString} = nothing,
    arguments::Union{Nothing, AbstractVector} = nothing,
)
    prompt_name = String(name)
    isempty(strip(prompt_name)) && throw(ArgumentError("Prompt name cannot be empty."))
    norm_args = Dict{String, Any}[]
    if !isnothing(arguments)
        for arg in arguments
            if arg isa AbstractString || arg isa Symbol
                push!(norm_args, Dict{String, Any}("name" => String(arg), "required" => true))
            elseif arg isa AbstractDict || arg isa NamedTuple
                d = Dict{String, Any}(string(k) => v for (k, v) in pairs(arg))
                haskey(d, "name") || throw(ArgumentError("Prompt argument spec must include `name`."))
                push!(norm_args, d)
            else
                throw(ArgumentError("Unsupported prompt argument spec: $(typeof(arg))"))
            end
        end
    end
    state = _get_or_create_mcp_state!(app)
    entry = MCPPromptEntry(
        prompt_name,
        func,
        isnothing(description) ? nothing : String(description),
        norm_args,
    )
    lock(state.lock) do
        state.prompts[prompt_name] = entry
    end
    return func
end
