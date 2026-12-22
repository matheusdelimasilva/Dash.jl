import UUIDs
import DataStructures: OrderedDict

struct _BackgroundUndefined end
const BACKGROUND_UNDEFINED = _BackgroundUndefined()

struct _BackgroundPreventUpdate end

struct _BackgroundError
    msg::String
    backtrace::String
    cause::Any
end

function _validate_background_deps(deps::AbstractVector{<:Dependency}, kind::AbstractString)
    for dep in deps
        if has_wildcard(dep)
            error(
                "Background callback `$(kind)` does not support dependencies with " *
                "pattern-matching wildcards. Received: $(repr(dep))"
            )
        end
    end
    return nothing
end

function _normalize_cache_by(cache_by)
    isnothing(cache_by) && return nothing
    if cache_by isa AbstractVector || cache_by isa Tuple
        fns = Any[]
        for f in cache_by
            isempty(methods(f)) && error("Each entry in `cache_by` must be a zero-argument callable function. Got: $(repr(f))")
            push!(fns, f)
        end
        return fns
    elseif !isempty(methods(cache_by))
        return Any[cache_by]
    else
        error("`cache_by` must be a zero-argument function, a vector/tuple of such functions, or `nothing`. Got: $(repr(cache_by))")
    end
end

function _normalize_cache_args_to_ignore(ignore)
    isnothing(ignore) && return Any[]
    if ignore isa AbstractVector || ignore isa Tuple
        return collect(Any, ignore)
    elseif ignore isa Integer || ignore isa AbstractString || ignore isa Symbol
        return Any[ignore]
    else
        error("`cache_args_to_ignore` must be an index, a collection of indices, or `nothing`. Got: $(repr(ignore))")
    end
end

function _normalize_progress(progress)
    isnothing(progress) && return (nothing, false)
    if progress isa Output
        outs = Output[progress]
        _validate_background_deps(outs, "progress")
        return (outs, false)
    elseif progress isa AbstractVector || progress isa Tuple
        isempty(progress) && return (nothing, false)
        outs = Output[]
        for item in progress
            item isa Output || error("Each entry in `progress` must be an `Output`. Got: $(repr(item))")
            push!(outs, item)
        end
        _validate_background_deps(outs, "progress")
        return (outs, true)
    else
        error("`progress` must be an `Output`, a vector/tuple of `Output`s, or `nothing`. Got: $(repr(progress))")
    end
end

function _normalize_progress_default(
    progress_outputs::Union{Nothing, Vector{Output}},
    progress_was_collection::Bool,
    progress_default
)
    isnothing(progress_default) && return nothing
    isnothing(progress_outputs) && error("`progress_default` requires `progress` to be set.")

    n = length(progress_outputs)
    defaults = if n == 1
        if progress_default isa Tuple && length(progress_default) == 1
            Any[progress_default[1]]
        elseif progress_default isa AbstractVector && length(progress_default) == 1 && progress_was_collection
            Any[progress_default[1]]
        elseif progress_default isa AbstractVector && length(progress_default) == 1 && !(progress_default[1] isa Component)
            Any[progress_default[1]]
        else
            Any[progress_default]
        end
    else
        if !(progress_default isa AbstractVector || progress_default isa Tuple) || length(progress_default) != n
            error("`progress` and `progress_default` must have the same length (expected $(n), got $(repr(progress_default))).")
        end
        collect(Any, progress_default)
    end

    result = Dict{String, Any}()
    for (out, val) in zip(progress_outputs, defaults)
        result[_raw_dep_string(out)] = _convert_prop_value(out.property, val)
    end
    return result
end

function _normalize_cancel(cancel)
    isnothing(cancel) && return nothing
    if cancel isa Input
        ins = Input[cancel]
        _validate_background_deps(ins, "cancel")
        return ins
    elseif cancel isa AbstractVector || cancel isa Tuple
        isempty(cancel) && return nothing
        ins = Input[]
        for item in cancel
            item isa Input || error("Each entry in `cancel` must be an `Input`. Got: $(repr(item))")
            push!(ins, item)
        end
        _validate_background_deps(ins, "cancel")
        return ins
    else
        error("`cancel` must be an `Input`, a vector/tuple of `Input`s, or `nothing`. Got: $(repr(cancel))")
    end
end

function normalize_background(;
    background::Bool = false,
    interval::Integer = 1000,
    progress = nothing,
    progress_default = nothing,
    cancel = nothing,
    cache_by = nothing,
    cache::Bool = false,
    cache_args_to_ignore = nothing,
    cache_ignore_triggered::Bool = true,
    manager = nothing
)
    !background && return nothing

    interval < 0 && error("`interval` must be non-negative. Got: $(interval)")
    if !isnothing(manager) && !(manager isa AbstractBackgroundCallbackManager)
        error("`manager` must be an `AbstractBackgroundCallbackManager` or `nothing`. Got: $(typeof(manager))")
    end

    progress_outputs, progress_was_collection = _normalize_progress(progress)
    normalized_progress_default = _normalize_progress_default(progress_outputs, progress_was_collection, progress_default)
    cancel_inputs = _normalize_cancel(cancel)
    normalized_cache_by = _normalize_cache_by(cache_by)
    normalized_ignore = _normalize_cache_args_to_ignore(cache_args_to_ignore)

    return BackgroundSpec(
        Int(interval),
        progress_outputs,
        normalized_progress_default,
        cancel_inputs,
        manager,
        normalized_cache_by,
        cache,
        normalized_ignore,
        cache_ignore_triggered
    )
end

# ---------------------------------------------------------------------------
# Abstract manager interface
# ---------------------------------------------------------------------------

manager_cache_by(::AbstractBackgroundCallbackManager) = nothing

function effective_cache_by(m::AbstractBackgroundCallbackManager, spec::BackgroundSpec)
    !isnothing(spec.cache_by) && return spec.cache_by
    spec.cache && return Any[]
    return manager_cache_by(m)
end

is_caching_enabled(m::AbstractBackgroundCallbackManager, spec::BackgroundSpec) =
    !isnothing(effective_cache_by(m, spec))

function _canonical_key_value(v)
    if v isa AbstractDict
        ks = sort!(String[String(k) for k in keys(v)])
        return Any["dict", Any[Any[k, _canonical_key_value(haskey(v, k) ? v[k] : v[Symbol(k)])] for k in ks]]
    elseif v isa NamedTuple
        ks = sort!(collect(keys(v)))
        return Any["nt", Any[Any[String(k), _canonical_key_value(v[k])] for k in ks]]
    elseif v isa AbstractVector || v isa Tuple
        return Any["seq", Any[_canonical_key_value(x) for x in v]]
    elseif v isa Symbol
        return Any["sym", String(v)]
    elseif v isa Union{Nothing, Bool, Number, AbstractString}
        return v
    else
        return Any["repr", repr(v)]
    end
end

function build_cache_key(
    m::AbstractBackgroundCallbackManager,
    callback_id::AbstractString,
    args::AbstractVector,
    changed_props,
    spec::BackgroundSpec
)::String
    ignore_set = Set(spec.cache_args_to_ignore)
    filtered_args = isempty(ignore_set) ? args : Any[arg for (i, arg) in enumerate(args) if !(i in ignore_set)]

    payload = Dict{String, Any}(
        "callback" => String(callback_id),
        "args" => _canonical_key_value(filtered_args),
        "triggered" => spec.cache_ignore_triggered ? nothing : _canonical_key_value(changed_props)
    )

    cache_fns = effective_cache_by(m, spec)
    if !isnothing(cache_fns)
        payload["cache_by"] = Any[_canonical_key_value(f()) for f in cache_fns]
    else
        payload["nonce"] = string(UUIDs.uuid4())
    end

    return bytes2hex(SHA.sha256(JSON3.write(payload)))
end

function start_job!(m::AbstractBackgroundCallbackManager, cache_key::AbstractString, func, args, ctx, spec::BackgroundSpec)
    error("start_job! not implemented for $(typeof(m))")
end

function terminate_job!(m::AbstractBackgroundCallbackManager, job_id::AbstractString)
    error("terminate_job! not implemented for $(typeof(m))")
end

function job_running(m::AbstractBackgroundCallbackManager, job_id::AbstractString)
    error("job_running not implemented for $(typeof(m))")
end

function get_progress!(m::AbstractBackgroundCallbackManager, cache_key::AbstractString, job_id::AbstractString)
    error("get_progress! not implemented for $(typeof(m))")
end

function get_updated_props!(m::AbstractBackgroundCallbackManager, cache_key::AbstractString, job_id::AbstractString)
    error("get_updated_props! not implemented for $(typeof(m))")
end

function result_ready(m::AbstractBackgroundCallbackManager, cache_key::AbstractString, job_id::AbstractString)
    error("result_ready not implemented for $(typeof(m))")
end

function get_result!(m::AbstractBackgroundCallbackManager, cache_key::AbstractString, job_id::AbstractString)
    error("get_result! not implemented for $(typeof(m))")
end

cleanup_job!(::AbstractBackgroundCallbackManager, ::AbstractString) = nothing
# Whether the manager still tracks `job_id`. Managers that cannot tell keep every job.
job_known(::AbstractBackgroundCallbackManager, ::AbstractString) = true
clear_cache!(::AbstractBackgroundCallbackManager) = nothing

# ---------------------------------------------------------------------------
# Default in-process TaskBackgroundCallbackManager
# ---------------------------------------------------------------------------

mutable struct _BackgroundJob
    job_id::String
    cache_key::String
    cached::Bool
    running::Bool
    cancelled::Bool
    from_cache::Bool
    task::Union{Nothing, Task}
    ctx::Any
    progress::Any
    pending_props::Dict{String, Dict{String, Any}}
    result::Any
    last_used::Float64 # when it finished or was last polled, whichever is later
end

struct _CachedResult
    value::Any
    created_at::Float64
end

"""
    TaskBackgroundCallbackManager(; cache_by = nothing, expire = nothing,
        cache_maxsize = 128, job_ttl = 3600)

Default in-process [`AbstractBackgroundCallbackManager`](@ref) that executes background
callbacks on Julia tasks via `Threads.@spawn` and stores results in memory.

- `cache_by`: optional zero-arg function or collection of zero-arg functions enabling
  result caching for all background callbacks using this manager.
- `expire`: optional cache entry time-to-live in seconds (`nothing` means no expiry).
- `cache_maxsize`: most results kept in the cache; the least recently used are dropped first
  (`nothing` means no limit).
- `job_ttl`: seconds a finished job is kept for a browser that stopped polling, for example
  because its tab was closed (`nothing` keeps it forever). Checked whenever a job starts.
"""
mutable struct TaskBackgroundCallbackManager <: AbstractBackgroundCallbackManager
    cache_by::Union{Nothing, Vector{Any}}
    expire::Union{Nothing, Float64}
    cache_maxsize::Union{Nothing, Int}
    job_ttl::Union{Nothing, Float64}
    jobs::Dict{String, _BackgroundJob}
    cache::OrderedDict{String, _CachedResult} # least recently used first
    lock::ReentrantLock

    function TaskBackgroundCallbackManager(;
        cache_by = nothing,
        expire::Union{Nothing, Real} = nothing,
        cache_maxsize::Union{Nothing, Integer} = 128,
        job_ttl::Union{Nothing, Real} = 3600,
    )
        exp_val = isnothing(expire) ? nothing : Float64(expire)
        !isnothing(exp_val) && exp_val < 0 && error("`expire` must be non-negative or `nothing`.")
        !isnothing(cache_maxsize) && cache_maxsize < 1 && error("`cache_maxsize` must be positive or `nothing`.")
        !isnothing(job_ttl) && job_ttl < 0 && error("`job_ttl` must be non-negative or `nothing`.")
        return new(
            _normalize_cache_by(cache_by),
            exp_val,
            isnothing(cache_maxsize) ? nothing : Int(cache_maxsize),
            isnothing(job_ttl) ? nothing : Float64(job_ttl),
            Dict{String, _BackgroundJob}(),
            OrderedDict{String, _CachedResult}(),
            ReentrantLock()
        )
    end
end

manager_cache_by(m::TaskBackgroundCallbackManager) = m.cache_by

function _is_cache_entry_valid(m::TaskBackgroundCallbackManager, entry::_CachedResult)
    isnothing(m.expire) && return true
    return (time() - entry.created_at) <= m.expire
end

# The helpers below must be called with `m.lock` held.

function _touch_job!(m::TaskBackgroundCallbackManager, job_id::AbstractString)
    job = get(m.jobs, String(job_id), nothing)
    isnothing(job) || (job.last_used = time())
    return job
end

# Forget finished jobs whose browser never came back for the result.
function _prune_jobs!(m::TaskBackgroundCallbackManager)
    isnothing(m.job_ttl) && return nothing
    now = time()
    filter!(((_, job),) -> job.running || (now - job.last_used) <= m.job_ttl, m.jobs)
    return nothing
end

function _store_cached!(m::TaskBackgroundCallbackManager, key::String, value)
    delete!(m.cache, key) # reinsert at the most recently used end
    m.cache[key] = _CachedResult(value, time())
    filter!(((_, entry),) -> _is_cache_entry_valid(m, entry), m.cache)
    while !isnothing(m.cache_maxsize) && length(m.cache) > m.cache_maxsize
        delete!(m.cache, first(keys(m.cache)))
    end
    return nothing
end

function _merge_props!(dest::Dict{String, Dict{String, Any}}, src::Dict{String, Dict{String, Any}})
    for (comp_id, props) in src
        target = get!(Dict{String, Any}, dest, comp_id)
        for (prop, val) in props
            target[prop] = val
        end
    end
    return dest
end

function _drain_ctx_props!(job::_BackgroundJob)
    isnothing(job.ctx) && return nothing
    old = take_updated_props!(job.ctx)
    isempty(old) && return nothing
    _merge_props!(job.pending_props, old)
    return nothing
end

function _normalize_progress_update(val, n_outputs::Int)
    if n_outputs == 1
        if val isa Tuple && length(val) == 1
            return Any[val[1]]
        elseif val isa AbstractVector && length(val) == 1 && !(val[1] isa Component)
            return Any[val[1]]
        else
            return Any[val]
        end
    else
        if !(val isa Tuple || val isa AbstractVector) || length(val) != n_outputs
            error("`set_progress` expected $(n_outputs) values, got: $(repr(val))")
        end
        return collect(Any, val)
    end
end

function start_job!(
    m::TaskBackgroundCallbackManager,
    cache_key::AbstractString,
    func,
    args::AbstractVector,
    ctx,
    spec::BackgroundSpec
)::String
    key = String(cache_key)
    job_id = string(UUIDs.uuid4())
    cached = is_caching_enabled(m, spec)

    cached_hit = lock(m.lock) do
        _prune_jobs!(m)
        if cached && haskey(m.cache, key)
            entry = m.cache[key]
            if _is_cache_entry_valid(m, entry)
                delete!(m.cache, key)
                m.cache[key] = entry # now the most recently used
                job = _BackgroundJob(
                    job_id, key, true, false, false, true,
                    nothing, nothing, nothing, Dict{String, Dict{String, Any}}(), entry.value, time()
                )
                m.jobs[job_id] = job
                return true
            else
                delete!(m.cache, key)
            end
        end
        return false
    end

    cached_hit && return job_id

    job = _BackgroundJob(
        job_id, key, cached, true, false, false,
        nothing, ctx, nothing, Dict{String, Dict{String, Any}}(), BACKGROUND_UNDEFINED, time()
    )
    lock(m.lock) do
        m.jobs[job_id] = job
    end

    has_progress = !isnothing(spec.progress)
    n_progress = has_progress ? length(spec.progress) : 0

    set_progress = has_progress ? function (val)
        normalized = _normalize_progress_update(val, n_progress)
        lock(m.lock) do
            job.cancelled && return nothing
            job.progress = normalized
            _drain_ctx_props!(job)
        end
        return nothing
    end : nothing

    task = Threads.@spawn begin
        outcome = try
            with_callback_context(ctx) do
                if has_progress
                    func(set_progress, args...)
                else
                    func(args...)
                end
            end
        catch err
            if err isa PreventUpdate
                _BackgroundPreventUpdate()
            else
                bt = sprint(Base.show_backtrace, catch_backtrace())
                msg = err isa ErrorException ? err.msg : sprint(showerror, err)
                _BackgroundError(msg, bt, err)
            end
        end

        lock(m.lock) do
            job.running = false
            job.last_used = time()
            if job.cancelled
                # Cancelled job's result and side effects are discarded.
                job.progress = nothing
                empty!(job.pending_props)
                if !isnothing(job.ctx)
                    take_updated_props!(job.ctx)
                end
                job.result = BACKGROUND_UNDEFINED
            else
                _drain_ctx_props!(job)
                job.result = outcome
                if job.cached && !(outcome isa _BackgroundError)
                    _store_cached!(m, key, outcome)
                end
            end
        end
        return nothing
    end

    lock(m.lock) do
        job.task = task
    end
    return job_id
end

function terminate_job!(m::TaskBackgroundCallbackManager, job_id::AbstractString)::Bool
    return lock(m.lock) do
        # The running task keeps its own reference and sees `cancelled` when it finishes.
        job = pop!(m.jobs, String(job_id), nothing)
        isnothing(job) && return false
        job.cancelled = true
        job.running = false
        job.progress = nothing
        empty!(job.pending_props)
        job.result = BACKGROUND_UNDEFINED
        if !isnothing(job.ctx)
            take_updated_props!(job.ctx)
        end
        return true
    end
end

function job_running(m::TaskBackgroundCallbackManager, job_id::AbstractString)::Bool
    return lock(m.lock) do
        job = get(m.jobs, String(job_id), nothing)
        return !isnothing(job) && job.running && !job.cancelled
    end
end

function get_progress!(m::TaskBackgroundCallbackManager, cache_key::AbstractString, job_id::AbstractString)
    return lock(m.lock) do
        job = get(m.jobs, String(job_id), nothing)
        (isnothing(job) || job.cancelled || isnothing(job.progress)) && return nothing
        prog = job.progress
        job.progress = nothing
        return prog
    end
end

function get_updated_props!(m::TaskBackgroundCallbackManager, cache_key::AbstractString, job_id::AbstractString)::Dict{String, Dict{String, Any}}
    return lock(m.lock) do
        job = get(m.jobs, String(job_id), nothing)
        (isnothing(job) || job.cancelled) && return Dict{String, Dict{String, Any}}()
        _drain_ctx_props!(job)
        isempty(job.pending_props) && return Dict{String, Dict{String, Any}}()
        out = job.pending_props
        job.pending_props = Dict{String, Dict{String, Any}}()
        return out
    end
end

function result_ready(m::TaskBackgroundCallbackManager, cache_key::AbstractString, job_id::AbstractString)::Bool
    return lock(m.lock) do
        job = get(m.jobs, String(job_id), nothing)
        if !isnothing(job)
            !job.cancelled && job.result !== BACKGROUND_UNDEFINED && return true
        end
        key = String(cache_key)
        if haskey(m.cache, key)
            entry = m.cache[key]
            if _is_cache_entry_valid(m, entry)
                return true
            else
                delete!(m.cache, key)
            end
        end
        return false
    end
end

function get_result!(m::TaskBackgroundCallbackManager, cache_key::AbstractString, job_id::AbstractString)
    return lock(m.lock) do
        job = _touch_job!(m, job_id)
        (isnothing(job) || job.cancelled) && return BACKGROUND_UNDEFINED
        return job.result
    end
end

function cleanup_job!(m::TaskBackgroundCallbackManager, job_id::AbstractString)
    lock(m.lock) do
        delete!(m.jobs, String(job_id))
    end
    return nothing
end

job_known(m::TaskBackgroundCallbackManager, job_id::AbstractString) =
    lock(() -> haskey(m.jobs, String(job_id)), m.lock)

function clear_cache!(m::TaskBackgroundCallbackManager)
    lock(m.lock) do
        empty!(m.cache)
    end
    return nothing
end

# ---------------------------------------------------------------------------
# App-level background manager registry (WeakKeyDict-backed)
# ---------------------------------------------------------------------------

mutable struct _AppBackgroundState
    default_manager::Union{Nothing, AbstractBackgroundCallbackManager}
    managers::Vector{AbstractBackgroundCallbackManager}
    job_managers::Dict{String, AbstractBackgroundCallbackManager}
    cancel_inputs_registered::Set{String}
    lock::ReentrantLock
    _AppBackgroundState() = new(
        nothing,
        AbstractBackgroundCallbackManager[],
        Dict{String, AbstractBackgroundCallbackManager}(),
        Set{String}(),
        ReentrantLock()
    )
end

const _APP_BACKGROUND_STATES = WeakKeyDict{DashApp, _AppBackgroundState}()
const _APP_BACKGROUND_STATES_LOCK = ReentrantLock()

function _get_app_background_state(app::DashApp)::_AppBackgroundState
    return lock(_APP_BACKGROUND_STATES_LOCK) do
        get!(_AppBackgroundState, _APP_BACKGROUND_STATES, app)
    end
end

"""
    set_background_manager!(app::DashApp, manager::AbstractBackgroundCallbackManager)

Configure the default background callback manager for `app`.
"""
function set_background_manager!(app::DashApp, manager::AbstractBackgroundCallbackManager)
    state = _get_app_background_state(app)
    lock(state.lock) do
        state.default_manager = manager
        if !(manager in state.managers)
            push!(state.managers, manager)
        end
    end
    return manager
end

"""
    get_background_manager(app::DashApp)::AbstractBackgroundCallbackManager

Return the default background callback manager for `app`, lazily creating a
[`TaskBackgroundCallbackManager`](@ref) if none has been configured.
"""
function get_background_manager(app::DashApp)::AbstractBackgroundCallbackManager
    state = _get_app_background_state(app)
    return lock(state.lock) do
        if isnothing(state.default_manager)
            mgr = TaskBackgroundCallbackManager()
            state.default_manager = mgr
            push!(state.managers, mgr)
        end
        return state.default_manager
    end
end

function _resolve_background_manager(app::DashApp, spec::BackgroundSpec)::AbstractBackgroundCallbackManager
    if !isnothing(spec.manager)
        state = _get_app_background_state(app)
        lock(state.lock) do
            if !(spec.manager in state.managers)
                push!(state.managers, spec.manager)
            end
        end
        return spec.manager
    end
    return get_background_manager(app)
end

function _record_app_job!(app::DashApp, job_id::AbstractString, manager::AbstractBackgroundCallbackManager)
    state = _get_app_background_state(app)
    lock(state.lock) do
        # Also forget jobs their manager has dropped since (finished but never collected).
        filter!(((id, mgr),) -> job_known(mgr, id), state.job_managers)
        state.job_managers[String(job_id)] = manager
        if !(manager in state.managers)
            push!(state.managers, manager)
        end
    end
    return nothing
end

function _forget_app_job!(app::DashApp, job_id::AbstractString)
    state = _get_app_background_state(app)
    lock(state.lock) do
        delete!(state.job_managers, String(job_id))
    end
    return nothing
end

function _terminate_app_jobs!(app::DashApp, job_ids::AbstractVector{<:AbstractString})
    isempty(job_ids) && return nothing
    state = _get_app_background_state(app)
    for raw_id in job_ids
        job_id = String(raw_id)
        isempty(job_id) && continue
        mgr, fallback_mgrs = lock(state.lock) do
            m = pop!(state.job_managers, job_id, nothing)
            (m, copy(state.managers))
        end
        if !isnothing(mgr)
            terminate_job!(mgr, job_id)
        else
            for m in fallback_mgrs
                terminate_job!(m, job_id) && break
            end
        end
    end
    return nothing
end

function _register_cancel_callbacks!(app::DashApp, cancel_inputs::Vector{Input})
    state = _get_app_background_state(app)
    for c in cancel_inputs
        key = _raw_dep_string(c)
        already = lock(state.lock) do
            if key in state.cancel_inputs_registered
                true
            else
                push!(state.cancel_inputs_registered, key)
                false
            end
        end
        already && continue

        out_plain = Output(c.id, "id")
        plain_sym = Symbol(output_string(CallbackDeps(out_plain, Input[c], State[])))
        out_dep = if haskey(app.callbacks, plain_sym)
            Output(c.id, "id"; allow_duplicate = true)
        else
            out_plain
        end
        deps = CallbackDeps(out_dep, Input[c], State[])
        cb_sym = Symbol(output_string(deps))
        haskey(app.callbacks, cb_sym) && continue
        cancel_fn = _ -> NoUpdate()
        push!(app.callbacks, cb_sym => Callback(cancel_fn, deps, true))
    end
    return nothing
end
