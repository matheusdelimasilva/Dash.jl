dependency_id_string(id::NamedTuple) = sorted_json(id)
dependency_id_string(id::String) = sorted_json(id)

function dependency_string(dep::Dependency{Trait, String}) where {Trait}
    id_str = replace(dep.id, "." => "\\.")
    return "$(id_str).$(dep.property)"
end

function dependency_string(dep::Dependency{Trait, <:NamedTuple}) where {Trait}
    id_str = replace(sorted_json(dep.id), "." => "\\u002e")
    return "$(id_str).$(dep.property)"
end

_raw_dep_string(dep::Dependency) = "$(dep_id_string(dep)).$(dep.property)"

function _hash_inputs(inputs::Vector{<:Input})
    raw = join((_raw_dep_string(x) for x in inputs), ".")
    return bytes2hex(SHA.sha256(raw))
end

function _output_dep_string(out::Output, hashed_inputs::Ref{Union{Nothing, String}}, inputs::Vector{<:Input})
    id_prop = dependency_string(out)
    if out.allow_duplicate
        if isnothing(hashed_inputs[])
            hashed_inputs[] = _hash_inputs(inputs)
        end
        return "$(id_prop)@$(hashed_inputs[])"
    end
    return id_prop
end

function output_string(deps::CallbackDeps)
    if isempty(deps.output)
        return _hash_inputs(deps.input)
    end
    hashed_inputs = Ref{Union{Nothing, String}}(nothing)
    if deps.multi_out
        return ".." *
            join((_output_dep_string(o, hashed_inputs, deps.input) for o in deps.output), "...") *
            ".."
    end
    return _output_dep_string(deps.output[1], hashed_inputs, deps.input)
end


"""
    function callback!(func::Union{Function, ClientsideFunction, String},
        app::DashApp,
        output::Union{Vector{Output}, Output},
        input::Union{Vector{Input}, Input},
        state::Union{Vector{State}, State} = [];
        prevent_initial_call = nothing,
        running = nothing,
        on_error = nothing
        )

Create a callback that updates the output by calling function `func`.

# Examples

```julia
app = dash() do
    html_div() do
        dcc_input(id="graphTitle", value="Let's Dance!", type = "text"),
        dcc_input(id="graphTitle2", value="Let's Dance!", type = "text"),
        html_div(id="outputID"),
        html_div(id="outputID2")

    end
end
callback!(app, [Output("outputID2", "children"), Output("outputID", "children")],
    Input("graphTitle", "value"),
    State("graphTitle", "type")
    ) do inputValue, stateType
    return (stateType * "..." * inputValue, inputValue)
end
```
"""
function callback!(func::Union{Function, ClientsideFunction, String},
     app::DashApp,
     output::Union{Vector{<:Output}, Output},
     input::Union{Vector{<:Input}, Input},
     state::Union{Vector{<:State}, State} = State[];
     kwargs...
     )
     return _callback!(func, app, CallbackDeps(output, input, state);
         kwargs...)
end

"""
    function callback!(func::Union{Function, ClientsideFunction, String},
        app::DashApp,
        input::Union{Vector{Input}, Input},
        state::Union{Vector{State}, State} = [];
        prevent_initial_call = nothing,
        running = nothing,
        on_error = nothing
        )

Create a no-output callback triggered by `input` (for example, updating components via `set_props` or running side effects).
"""
function callback!(func::Union{Function, ClientsideFunction, String},
     app::DashApp,
     input::Union{Vector{<:Input}, Input},
     state::Union{Vector{<:State}, State} = State[];
     kwargs...
     )
     return _callback!(func, app, CallbackDeps(Output[], input, state, false);
         kwargs...)
end

"""
    function callback!(func::Union{Function, ClientsideFunction, String},
        app::DashApp,
        deps...;
        prevent_initial_call = nothing,
        running = nothing,
        on_error = nothing
        )

Create a callback that updates the output by calling function `func`.
"Flat" version of `callback!` function, `deps` must be ``[Output...,] Input...[, State...]``

# Examples

```julia
app = dash() do
    html_div() do
        dcc_input(id="graphTitle", value="Let's Dance!", type = "text"),
        dcc_input(id="graphTitle2", value="Let's Dance!", type = "text"),
        html_div(id="outputID"),
        html_div(id="outputID2")

    end
end
callback!(app,
    Output("outputID2", "children"),
    Output("outputID", "children"),
    Input("graphTitle", "value"),
    State("graphTitle", "type")
    ) do  inputValue, stateType
    return (stateType * "..." * inputValue, inputValue)
end
```
"""
function callback!(func::Union{Function, ClientsideFunction, String},
     app::DashApp,
     deps::Dependency...;
     kwargs...
     )
     output = Output[]
     input = Input[]
     state = State[]
     _process_callback_args(deps, (output, input, state))
     return _callback!(func, app, CallbackDeps(output, input, state, length(output) > 1);
         kwargs...)
end

function _process_callback_args(args::Tuple{T, Vararg}, dest::Tuple{Vector{T}, Vararg}) where {T}
    push!(dest[1], args[1])
    _process_callback_args(Base.tail(args), dest)
end
function _process_callback_args(args::Tuple{}, dest::Tuple{Vector{T}, Vararg}) where {T}
end
function _process_callback_args(args::Tuple, dest::Tuple{Vector{T}, Vararg}) where {T}
    _process_callback_args(args, Base.tail(dest))
end
function _process_callback_args(args::Tuple, dest::Tuple{})
    error("The callback method must received first all Outputs, then all Inputs, then all States")
end
function _process_callback_args(args::Tuple{}, dest::Tuple{})
end

_is_initial_duplicate(val) = val == "initial_duplicate" || val === :initial_duplicate

function _resolve_prevent_initial_call(app::DashApp, deps::CallbackDeps, prevent_initial_call)
    config_prevent = get_setting(app, :prevent_initial_callbacks)
    if !isnothing(prevent_initial_call) && !(prevent_initial_call isa Bool) && !_is_initial_duplicate(prevent_initial_call)
        error("prevent_initial_call must be a Bool, nothing, \"initial_duplicate\", or :initial_duplicate. Got: $(repr(prevent_initial_call))")
    end

    effective = isnothing(prevent_initial_call) ? config_prevent : prevent_initial_call
    if any(o -> o.allow_duplicate, deps.output) &&
       !_is_initial_duplicate(effective) &&
       !_is_initial_duplicate(config_prevent) &&
       effective !== true
        error(
            "allow_duplicate requires prevent_initial_call to be true. " *
            "The order of the call is not guaranteed to be the same on every page load. " *
            "To enable duplicate callback with initial call, set prevent_initial_call=\"initial_duplicate\" (or :initial_duplicate)."
        )
    end

    return effective === true
end

function _convert_prop_value(prop::AbstractString, value)
    dashval = DashBase.to_dash(value)
    return prop == "figure" ? modernize_figure(dashval) : dashval
end

function normalize_running(running)
    isnothing(running) && return nothing

    items = if running isa Tuple && length(running) == 3 && running[1] isa Output
        (running,)
    elseif running isa AbstractVector || running isa Tuple
        isempty(running) && return nothing
        running
    else
        error("`running` must be a 3-tuple `(Output(...), during, after)` or a collection of such 3-tuples.")
    end

    running_on = Dict{String, Any}()
    running_off = Dict{String, Any}()
    for item in items
        if !((item isa Tuple || item isa AbstractVector) && length(item) == 3 && item[1] isa Output)
            error("Each entry in `running` must be a 3-tuple `(Output(...), during, after)`. Got: $(repr(item))")
        end
        out = item[1]
        key = _raw_dep_string(out)
        running_on[key] = _convert_prop_value(out.property, item[2])
        running_off[key] = _convert_prop_value(out.property, item[3])
    end

    return (running = running_on, runningOff = running_off)
end

function _wildcard_keys(dep::Dependency, wild::Wildcard)
    dep.id isa NamedTuple || return Symbol[]
    return sort!([k for (k, v) in pairs(dep.id) if v == wild])
end

function check_wildcards(deps::CallbackDeps)
    for out in deps.output
        if !isempty(_wildcard_keys(out, ALLSMALLER))
            error("Output $(dependency_string(out)) cannot use ALLSMALLER wildcard. Allowed wildcards for Outputs are: MATCH, ALL.")
        end
    end

    out0_match_keys = isempty(deps.output) ? Symbol[] : _wildcard_keys(deps.output[1], MATCH)
    for i in 2:length(deps.output)
        if _wildcard_keys(deps.output[i], MATCH) != out0_match_keys
            error(
                "Mismatched MATCH wildcards across Outputs: $(dependency_string(deps.output[i])) " *
                "does not have MATCH on the same keys as $(dependency_string(deps.output[1]))."
            )
        end
    end

    outputs_have_match = !isempty(out0_match_keys)
    for (cls, items) in (("Input", deps.input), ("State", deps.state))
        for dep in items
            allsmaller_keys = _wildcard_keys(dep, ALLSMALLER)
            checked_keys = outputs_have_match ? vcat(_wildcard_keys(dep, MATCH), allsmaller_keys) : allsmaller_keys
            diff_keys = setdiff(checked_keys, out0_match_keys)
            if !isempty(diff_keys)
                sort!(diff_keys)
                error(
                    "$(cls) $(dependency_string(dep)) has MATCH or ALLSMALLER on key(s) $(join(diff_keys, ", ")) " *
                    "without a matching MATCH wildcard in Outputs."
                )
            end
        end
    end
end

function check_duplicate_outputs(app::DashApp, deps::CallbackDeps, out_symbol::Symbol)
    for i in 1:length(deps.output)
        for j in (i + 1):length(deps.output)
            if deps.output[i] == deps.output[j]
                error("Duplicate outputs in the same callback are not allowed. Offending output: $(dependency_string(deps.output[j]))")
            end
        end
    end

    haskey(app.callbacks, out_symbol) && error("Multiple callbacks can not target the same output. Offending output: $(out_symbol)")

    isempty(deps.output) && return nothing

    new_input_hash = nothing
    for new_out in deps.output
        for existing_cb in values(app.callbacks)
            existing_hash = nothing
            for existing_out in existing_cb.dependencies.output
                new_out == existing_out || continue
                if !new_out.allow_duplicate && !existing_out.allow_duplicate
                    error("Multiple callbacks can not target the same output. Offending output: $(dependency_string(new_out))")
                elseif new_out.allow_duplicate && existing_out.allow_duplicate
                    if isnothing(new_input_hash)
                        new_input_hash = _hash_inputs(deps.input)
                    end
                    if isnothing(existing_hash)
                        existing_hash = _hash_inputs(existing_cb.dependencies.input)
                    end
                    if new_input_hash == existing_hash
                        error("Multiple callbacks can not target the same output. Offending output: $(dependency_string(new_out))@$(new_input_hash)")
                    end
                end
            end
        end
    end
    return nothing
end

function _callback!(
    func::Union{Function, ClientsideFunction, String},
    app::DashApp,
    deps::CallbackDeps;
    prevent_initial_call = nothing,
    running = nothing,
    on_error = nothing,
    background::Bool = false,
    interval::Integer = 1000,
    progress = nothing,
    progress_default = nothing,
    cancel = nothing,
    cache_by = nothing,
    cache::Bool = false,
    cache_args_to_ignore = nothing,
    cache_ignore_triggered::Bool = true,
    manager = nothing,
    api_endpoint::Union{Nothing, AbstractString} = nothing,
    mcp_enabled::Union{Nothing, Bool} = nothing,
    hidden::Union{Nothing, Bool} = nothing,
    websocket::Bool = false,
    persistent::Bool = false,
    stream::Bool = false,
    compress_payload::Bool = false,
    compress_threshold::Integer = 5_000
)
    if background && !(func isa Function)
        error("Clientside callbacks cannot be background callbacks.")
    end
    if !isnothing(api_endpoint) && !(func isa Function)
        error("Clientside callbacks cannot be exposed with `api_endpoint`.")
    end
    if websocket && !(func isa Function)
        error("Clientside callbacks cannot use `websocket = true`.")
    end
    if stream && !(func isa Function)
        throw(StreamCallbackError("Clientside callbacks cannot be streaming callbacks."))
    end
    out_str = output_string(deps)
    if stream
        if background
            throw(BackgroundCallbackError(
                "Streaming callback '$(out_str)' cannot be combined with background=true: background callbacks return a single result."
            ))
        end
        if !isnothing(api_endpoint)
            throw(StreamCallbackError(
                "Streaming callback '$(out_str)' cannot be combined with api_endpoint: API endpoints expect a single JSON result."
            ))
        end
    end
    if compress_threshold < 0
        error("`compress_threshold` must be non-negative. Got: $(compress_threshold)")
    end
    normalized_background = normalize_background(;
        background = background,
        interval = interval,
        progress = progress,
        progress_default = progress_default,
        cancel = cancel,
        cache_by = cache_by,
        cache = cache,
        cache_args_to_ignore = cache_args_to_ignore,
        cache_ignore_triggered = cache_ignore_triggered,
        manager = manager
    )
    check_callback(func, app, deps; on_error = on_error, background = normalized_background, stream = stream)
    resolved_prevent_initial = _resolve_prevent_initial_call(app, deps, prevent_initial_call)
    normalized_running = normalize_running(running)

    out_symbol = Symbol(out_str)
    check_duplicate_outputs(app, deps, out_symbol)

    callback_func = make_callback_func!(app, func, deps)
    push!(
        app.callbacks,
        out_symbol => Callback(
            callback_func,
            deps,
            resolved_prevent_initial;
            running = normalized_running,
            on_error = on_error,
            background = normalized_background,
            hidden = hidden,
            websocket = websocket,
            persistent = persistent,
            stream = stream,
            compress_payload = compress_payload,
            compress_threshold = compress_threshold
        )
    )
    if !isnothing(normalized_background) && !isnothing(normalized_background.cancel)
        _register_cancel_callbacks!(app, normalized_background.cancel)
    end
    # As in Python, the endpoint calls the user's function directly with the JSON arguments.
    isnothing(api_endpoint) || _register_api_endpoint!(app, api_endpoint, func)
    isnothing(mcp_enabled) || mcp_tool!(app, out_symbol; enabled = mcp_enabled)
    return app.callbacks
end


make_callback_func!(app::DashApp, func::Union{Function, ClientsideFunction}, deps::CallbackDeps) = func

function make_callback_func!(app::DashApp, func::String, deps::CallbackDeps)
    if isempty(deps.output)
        namespace = "_dashprivate_clientside_funcs"
        function_name = bytes2hex(SHA.sha256(func))
    else
        first_output = first(deps.output)
        namespace = "_dashprivate_$(first_output.id)"
        function_name = first_output.allow_duplicate ? "$(first_output.property)@$(_hash_inputs(deps.input))" : "$(first_output.property)"
    end

    # Escape the names only inside the script. The `ClientsideFunction` holds them as they are,
    # and is escaped when the dependencies are sent as JSON.
    namespace_js = JSON3.write(namespace)
    function_name_js = JSON3.write(function_name)

    function_string = """
            var clientside = window.dash_clientside = window.dash_clientside || {};
            var ns = clientside[$namespace_js] = clientside[$namespace_js] || {};
            ns[$function_name_js] = $func;
    """
    push!(app.inline_scripts, function_string)
    return ClientsideFunction(namespace, function_name)
end

function check_callback(func, app::DashApp, deps::CallbackDeps; on_error = nothing, background = nothing, stream::Bool = false)
    isempty(deps.input) && error("The callback method requires that one or more properly formatted inputs are passed.")

    if !isnothing(on_error) && isempty(methods(on_error))
        error("`on_error` must be a callable function or `nothing`.")
    end

    check_wildcards(deps)

    extra_args = ((!isnothing(background) && !isnothing(background.progress)) ? 1 : 0) + (stream ? 1 : 0)
    args_count = length(deps.state) + length(deps.input) + extra_args

    check_callback_func(func, args_count)
end

function check_callback_func(func::Function, args_count)
    !hasmethod(func, NTuple{args_count, Any}) && error("The arguments of the specified callback function do not align with the currently defined callback; please ensure that the arguments to `func` are properly defined.")
end
function check_callback_func(func, args_count)
end

include("background.jl")
