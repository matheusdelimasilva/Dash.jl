function split_single_callback_id(callback_id::AbstractString)
    parts = rsplit(callback_id, "."; limit = 2)
    raw_id = String(parts[1])
    id = startswith(raw_id, "{") ? replace(raw_id, "\\u002e" => ".") : replace(raw_id, "\\." => ".")
    return (id = id, property = String(parts[2]))
end
function split_callback_id(callback_id::AbstractString)
    if startswith(callback_id, "..")
        result = []
        push!.(Ref(result), split_single_callback_id.(split(callback_id[3:end-2], "...", keepempty = false)))
        return result
    end
    return split_single_callback_id(callback_id)
end

clean_property_name(prop::AbstractString) = String(first(split(prop, '@'; limit = 2)))
clean_property_name(prop::Symbol) = Symbol(clean_property_name(String(prop)))

input_to_arg(input) = get(input, :value, nothing)
input_to_arg(input::AbstractVector) = Any[input_to_arg(i) for i in input]

# Build a Vector{Any} so heterogeneous values (e.g. Int input, Bool state) are not type-promoted.
function make_args(inputs, state)
    args = Vector{Any}()
    sizehint!(args, length(inputs) + length(state))
    for i in inputs
        push!(args, input_to_arg(i))
    end
    for s in state
        push!(args, input_to_arg(s))
    end
    return args
end

res_to_vector(res) = res
res_to_vector(res::Vector) = res

function _push_to_res!(res, value, out::AbstractVector)
    value isa NoUpdate && return nothing
    _push_to_res!.(Ref(res), value, out)
    return nothing
end
function _push_to_res!(res, value, out)
    if !(value isa NoUpdate)
        id = dep_id_string(out.id)
        prop = Symbol(clean_property_name(out.property))
        dashval = DashBase.to_dash(value)
        prop === :figure && (dashval = modernize_figure(dashval))
        if haskey(res, id)
            push!(res[id], prop => dashval)
        else
            push!(res, id => Dict{Symbol, Any}(prop => dashval))
        end
    end
    return nothing
end

# Takes the recorded properties so that a task still running after the callback returns
# can't change them while the response is being serialized.
function _take_current_updated_props!()
    has_context(_callback_context_storage) || return nothing
    return take_updated_props!(get_context(_callback_context_storage))
end

function _resolve_error_handler(app, cb)
    !isnothing(cb.on_error) && return cb.on_error
    hasproperty(app, :on_error) && return getproperty(app, :on_error)
    return nothing
end

_single_element_vect(e::T) where {T} = T[e]
function process_callback_call(app, callback_id, outputs, inputs, state)
    cb = app.callbacks[callback_id]
    no_out = has_no_output(cb)
    args = make_args(inputs, state)

    handled_error = false
    res = try
        cb.func(args...)
    catch err
        err isa PreventUpdate && rethrow(err)
        error_handler = _resolve_error_handler(app, cb)
        isnothing(error_handler) && rethrow(err)
        handled_error = true
        error_handler(err)
    end

    if handled_error && isnothing(res) && !no_out
        res = NoUpdate()
    end

    response = Dict{String, Any}()
    if !no_out && !(res isa NoUpdate)
        res_vector = is_multi_out(cb) ? res : _single_element_vect(res)
        validate_callback_return(outputs, res_vector, callback_id)
        _push_to_res!(response, res_vector, outputs)
    end

    updated_props = _take_current_updated_props!()
    has_side_update = !isnothing(updated_props) && !isempty(updated_props)

    if isempty(response) && !has_side_update
        throw(PreventUpdate())
    end

    if has_side_update
        return Dict{Symbol, Any}(
            :response => response,
            :multi => true,
            :sideUpdate => updated_props
        )
    end
    return Dict(:response => response, :multi => true)
end

outputs_to_vector(out, is_multi) = is_multi ? out : [out]

function _query_param_values(target::AbstractString, key::AbstractString)
    query = HTTP.URI(target).query
    isempty(query) && return String[]
    vals = String[]
    for part in split(query, '&'; keepempty = false)
        kv = split(part, '='; limit = 2)
        k = HTTP.URIs.unescapeuri(kv[1])
        if k == key
            v = length(kv) == 2 ? HTTP.URIs.unescapeuri(kv[2]) : ""
            push!(vals, v)
        end
    end
    return vals
end

function _query_param_first(target::AbstractString, key::AbstractString)
    vals = _query_param_values(target, key)
    return isempty(vals) ? nothing : first(vals)
end

function _start_background_callback(app, cb, output, outputs_list, inputs, state, changedProps, request)
    bg_spec = cb.background
    manager = _resolve_background_manager(app, bg_spec)
    args = make_args(inputs, state)
    cache_key = build_cache_key(manager, String(output), args, changedProps, bg_spec)
    bg_ctx = CallbackContext(HTTP.Response(200), outputs_list, inputs, state, changedProps; request = request)
    job_id = start_job!(manager, cache_key, cb.func, args, bg_ctx, bg_spec)
    _record_app_job!(app, job_id, manager)

    data = Dict{String, Any}(
        "cacheKey" => cache_key,
        "job" => job_id
    )
    if !isnothing(bg_spec.cancel)
        data["cancel"] = [dependency_tuple(c) for c in bg_spec.cancel]
    end
    if !isnothing(bg_spec.progress_default)
        data["progressDefault"] = bg_spec.progress_default
    end
    return data
end

function _poll_background_callback(
    app,
    cb,
    output,
    outputs_list,
    context,
    cache_key::AbstractString,
    job_id_param::Union{Nothing, AbstractString}
)
    bg_spec = cb.background
    manager = _resolve_background_manager(app, bg_spec)
    job_id = isnothing(job_id_param) ? "" : String(job_id_param)

    cb_response = Dict{Symbol, Any}(:multi => true)

    if !isnothing(bg_spec.progress)
        prog_vals = get_progress!(manager, cache_key, job_id)
        if !isnothing(prog_vals)
            prog_dict = Dict{String, Any}()
            for (out_dep, val) in zip(bg_spec.progress, prog_vals)
                val isa NoUpdate && continue
                prog_dict[_raw_dep_string(out_dep)] = _convert_prop_value(out_dep.property, val)
            end
            if !isempty(prog_dict)
                cb_response[:progress] = prog_dict
            end
        end
    end

    raw_result = get_result!(manager, cache_key, job_id)
    running_now = !isempty(job_id) && job_running(manager, job_id)
    bg_updated_props = get_updated_props!(manager, cache_key, job_id)

    if raw_result === BACKGROUND_UNDEFINED
        if running_now
            if !isempty(bg_updated_props)
                cb_response[:sideUpdate] = bg_updated_props
            end
            return cb_response
        end
        # Cancelled, unknown, or already-completed job: close renderer poll loop with 204.
        if !isempty(job_id)
            cleanup_job!(manager, job_id)
            _forget_app_job!(app, job_id)
        end
        throw(PreventUpdate())
    end

    if !isempty(job_id)
        cleanup_job!(manager, job_id)
        _forget_app_job!(app, job_id)
    end

    no_out = has_no_output(cb)
    res = if raw_result isa _BackgroundPreventUpdate
        if !isempty(bg_updated_props)
            cb_response[:response] = Dict{String, Any}()
            cb_response[:sideUpdate] = bg_updated_props
            return cb_response
        end
        throw(PreventUpdate())
    elseif raw_result isa _BackgroundError
        exc = BackgroundCallbackError(raw_result.msg, raw_result.backtrace, raw_result.cause)
        error_handler = _resolve_error_handler(app, cb)
        isnothing(error_handler) && throw(exc)
        handled = with_callback_context(context) do
            error_handler(exc)
        end
        _merge_props!(bg_updated_props, take_updated_props!(context))
        (isnothing(handled) && !no_out) ? NoUpdate() : handled
    else
        raw_result
    end

    out_dict = Dict{String, Any}()
    if !no_out && !(res isa NoUpdate)
        res_vector = is_multi_out(cb) ? res : _single_element_vect(res)
        validate_callback_return(outputs_list, res_vector, output)
        _push_to_res!(out_dict, res_vector, outputs_list)
    end

    has_side_update = !isempty(bg_updated_props)
    if isempty(out_dict) && !has_side_update
        throw(PreventUpdate())
    end

    cb_response[:response] = out_dict
    if has_side_update
        cb_response[:sideUpdate] = bg_updated_props
    end
    return cb_response
end

_bad_callback_request(message) = HTTP.Response(
    400, ["Content-Type" => "application/json"], Vector{UInt8}(JSON3.write((error = message,))))

function process_callback(request::HTTP.Request, state::HandlerState)
    app = state.app
    response = HTTP.Response(200, ["Content-Type" => "application/json"])

    cancel_jobs = _query_param_values(request.target, "cancelJob")
    if !isempty(cancel_jobs)
        _terminate_app_jobs!(app, cancel_jobs)
    end
    old_jobs = _query_param_values(request.target, "oldJob")
    if !isempty(old_jobs)
        _terminate_app_jobs!(app, old_jobs)
    end

    params = try
        _read_callback_body(request)
    catch err
        err isa Union{PayloadDecompressionError, InvalidCallbackRequestError} && return _bad_callback_request(err.msg)
        rethrow(err)
    end

    # Multiplexed streaming control messages (streamDownlink / streamCancel)
    downlink = get(params, :streamDownlink, nothing)
    if !isnothing(downlink)
        if !get_setting(app, :stream_multiplexed)
            return HTTP.Response(403)
        end
        connection_id = get_stream_connection_id(app, request)
        isnothing(connection_id) && return HTTP.Response(403)
        from_val = get(downlink, :from, 0)
        from_seq = isnothing(from_val) ? 0 : Int(from_val)
        hub = _get_stream_hub(app)
        sub_info = _hub_subscribe!(hub, connection_id, from_seq)
        io = IOBuffer()
        if sub_info.gap
            write(io, _STREAM_RESET_LINE)
        else
            for (_, line) in sub_info.replay
                write(io, line)
            end
        end
        _hub_unsubscribe!(hub, connection_id, sub_info.sub, sub_info.token)
        return HTTP.Response(200, copy(STREAM_HEADERS), take!(io))
    end

    cancel = get(params, :streamCancel, nothing)
    if !isnothing(cancel)
        req_id = String(get(cancel, :requestId, ""))
        return _handle_stream_cancel!(app, request, req_id)
    end

    inputs = get(params, :inputs, [])
    cb_state = get(params, :state, [])
    isnothing(get(params, :output, nothing)) && return _bad_callback_request("The request has no callback output.")
    output = Symbol(params[:output])

    try
        cb = app.callbacks[output]
        is_multi = is_multi_out(cb)
        outputs_list = if has_no_output(cb)
            Any[]
        else
            raw_outputs = get(params, :outputs, nothing)
            if isnothing(raw_outputs)
                outputs_to_vector(split_callback_id(params[:output]), is_multi)
            else
                outputs_to_vector(raw_outputs, is_multi)
            end
        end
        changedProps = get(params, :changedPropIds, [])
        if is_stream(cb)
            stream_conn = get(params, :streamConnection, nothing)
            if !isnothing(stream_conn)
                req_id = String(get(stream_conn, :requestId, ""))
                return _handle_stream_uplink!(
                    app, cb, output, outputs_list, inputs, cb_state, changedProps, request, req_id
                )
            end
            return _buffer_direct_stream(
                app, cb, output, outputs_list, inputs, cb_state, changedProps, request
            )
        elseif is_background(cb)
            cache_key_param = _query_param_first(request.target, "cacheKey")
            if isnothing(cache_key_param)
                cb_result = _start_background_callback(
                    app, cb, output, outputs_list, inputs, cb_state, changedProps, request
                )
            else
                job_id_param = _query_param_first(request.target, "job")
                context = CallbackContext(response, outputs_list, inputs, cb_state, changedProps; request = request)
                cb_result = _poll_background_callback(
                    app, cb, output, outputs_list, context, cache_key_param, job_id_param
                )
            end
        else
            context = CallbackContext(response, outputs_list, inputs, cb_state, changedProps; request = request)
            cb_result = with_callback_context(context) do
                process_callback_call(app, output, outputs_list, inputs, cb_state)
            end
        end
        response.body = Vector{UInt8}(dash_json(cb_result))
    catch e
        if isa(e, PreventUpdate)
            return HTTP.Response(204)
        else
            rethrow(e)
        end
    end

    return response
end


function validate_callback_return(outputs, value, callback_id)
    !(isa(value, AbstractVector) || isa(value, Tuple)) &&
        throw(InvalidCallbackReturnValue(
            """
            The callback $callback_id is a multi-output.
            Expected the output type to be a list or tuple but got:
            $value
            """
        ))

    (length(value) != length(outputs)) &&
        throw(InvalidCallbackReturnValue(
            """
            Invalid number of output values for $callback_id.
            Expected $(length(outputs)), got $(length(value))
            """
        ))

    validate_return_item.(callback_id, eachindex(outputs), value, outputs)
end

validate_return_item(callback_id, i, value::NoUpdate, spec::AbstractVector) = nothing
function validate_return_item(callback_id, i, value::Union{<:AbstractVector, <:Tuple}, spec::AbstractVector)
    length(value) != length(spec) &&
        throw(InvalidCallbackReturnValue(
            """
            Invalid number of output values for $callback_id item $i.
            Expected $(length(spec)), got $(length(value))
            output spec: $spec
            output value: $value
            """
        ))
end
function validate_return_item(callback_id, i, value, spec::AbstractVector)
    throw(InvalidCallbackReturnValue(
            """
            The callback $callback_id ouput $i is a wildcard multi-output.
            Expected the output type to be a list or tuple but got:
            $value.
            output spec: $spec
            """
        ))
end
validate_return_item(callback_id, i, value, spec) = nothing
