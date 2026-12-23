const _WS_SHUTDOWN_SIGNAL = "__shutdown__"
const _WS_FLUSH_SIGNAL = "__flush__"
const _WS_DISCONNECTED = :_ws_disconnected
const _WS_TIMEOUT = :_ws_timeout
const _JS_MAX_SAFE_INTEGER = (Int64(1) << 53) - 1

const _ws_context_storage = TaskContextStorage()

"""
    DashWebsocketCallback

Real-time bidirectional WebSocket handle available inside WebSocket callbacks via
[`websocket_context()`](@ref).

Supports:
- `ws.is_shutdown` / `is_shutdown(ws)` — `true` once the WebSocket connection closes.
- `ws_set_prop(ws, component_id, prop_name, value)` — immediately push a property update to the client.
- `ws_get_prop(ws, component_id, prop_name; timeout = 30.0, path = nothing)` — request a current property
  value (or nested slice via `path`) from the client and wait for its response.
"""
struct DashWebsocketCallback
    renderer_id::String
    outbound::Channel{String}
    pending_get_props::Dict{String, Channel{Any}}
    pending_lock::ReentrantLock
    shutdown_event::Threads.Atomic{Bool}
end

is_shutdown(ws::DashWebsocketCallback)::Bool = getfield(ws, :shutdown_event)[]

function Base.getproperty(ws::DashWebsocketCallback, sym::Symbol)
    sym === :is_shutdown && return getfield(ws, :shutdown_event)[]
    return getfield(ws, sym)
end

function with_websocket_context(f, ws_cb::DashWebsocketCallback)
    return with_context(f, _ws_context_storage, ws_cb)
end

"""
    websocket_context() -> Union{DashWebsocketCallback, Nothing}

Return the active [`DashWebsocketCallback`](@ref) when called inside a WebSocket callback,
or `nothing` otherwise.
"""
function websocket_context()
    has_context(_ws_context_storage) || return nothing
    return get_context(_ws_context_storage)
end

function _queue_ws_raw!(outbound::Channel{String}, shutdown_event::Threads.Atomic{Bool}, text::String)
    shutdown_event[] && return false
    isopen(outbound) || return false
    try
        put!(outbound, text)
        return true
    catch
        return false
    end
end

function _queue_ws_json!(outbound::Channel{String}, shutdown_event::Threads.Atomic{Bool}, msg; flush::Bool = false)
    shutdown_event[] && return false
    ok = _queue_ws_raw!(outbound, shutdown_event, dash_json(msg))
    if ok && flush
        _queue_ws_raw!(outbound, shutdown_event, _WS_FLUSH_SIGNAL)
    end
    return ok
end

function _validate_prop_path(path)
    isnothing(path) && return nothing
    if !(path isa AbstractVector)
        throw(ArgumentError("path must be a Vector of string keys and integer indices"))
    end
    for (idx, key) in enumerate(path)
        if key isa Bool || !(key isa AbstractString || key isa Integer)
            throw(ArgumentError("path[$(idx)] must be a string or an integer"))
        end
        if key isa Integer && !(-_JS_MAX_SAFE_INTEGER <= key <= _JS_MAX_SAFE_INTEGER)
            throw(ArgumentError("path[$(idx)] must be a JavaScript safe integer"))
        end
    end
    return nothing
end

"""
    ws_set_prop(ws::DashWebsocketCallback, component_id, prop_name::AbstractString, value)

Immediately send a `set_props` message to the client over the active WebSocket connection.
"""
function ws_set_prop(ws::DashWebsocketCallback, component_id, prop_name::AbstractString, value)
    is_shutdown(ws) && return nothing
    prop = String(prop_name)
    dashval = DashBase.to_dash(value)
    prop == "figure" && (dashval = modernize_figure(dashval))
    msg = (
        type = "set_props",
        rendererId = ws.renderer_id,
        payload = (
            componentId = dep_id_string(component_id),
            props = Dict{String, Any}(prop => dashval),
        ),
    )
    _queue_ws_json!(ws.outbound, getfield(ws, :shutdown_event), msg; flush = false)
    return nothing
end

"""
    ws_get_prop(ws::DashWebsocketCallback, component_id, prop_name::AbstractString; timeout = 30.0, path = nothing)

Request a current property value (or nested slice via `path`) from the browser over the
active WebSocket connection and wait for the `get_props_response` reply.
"""
function ws_get_prop(
    ws::DashWebsocketCallback,
    component_id,
    prop_name::AbstractString;
    timeout::Real = 30.0,
    path = nothing,
)
    is_shutdown(ws) && throw(WebsocketDisconnected())
    _validate_prop_path(path)

    comp_id = dep_id_string(component_id)
    prop = String(prop_name)
    request_id = string(UUIDs.uuid4())
    resp_ch = Channel{Any}(2)

    lock(ws.pending_lock) do
        ws.pending_get_props[request_id] = resp_ch
    end

    payload = Dict{String, Any}(
        "componentId" => comp_id,
        "properties" => String[prop],
    )
    if !isnothing(path)
        payload["path"] = Any[p for p in path]
    end

    msg = (
        type = "get_props_request",
        rendererId = ws.renderer_id,
        requestId = request_id,
        payload = payload,
    )

    timer = Timer(Float64(timeout)) do _
        if isopen(resp_ch)
            try
                put!(resp_ch, _WS_TIMEOUT)
            catch
            end
        end
    end

    try
        _queue_ws_json!(ws.outbound, getfield(ws, :shutdown_event), msg; flush = true)
        result = take!(resp_ch)
        if result === _WS_DISCONNECTED
            throw(WebsocketDisconnected())
        elseif result === _WS_TIMEOUT
            throw(ErrorException("Timeout waiting for $(comp_id).$(prop)"))
        end
        if result isa AbstractDict
            if haskey(result, prop)
                return result[prop]
            elseif haskey(result, Symbol(prop))
                return result[Symbol(prop)]
            end
        end
        return nothing
    finally
        close(timer)
        lock(ws.pending_lock) do
            delete!(ws.pending_get_props, request_id)
        end
        isopen(resp_ch) && close(resp_ch)
    end
end

# --- Validation & Origin Check (CSWSH protection) ----------------------------

function _origin_matches_pattern(origin::AbstractString, pattern::AbstractString)::Bool
    pattern == "*" && return true
    pattern == origin && return true
    if endswith(pattern, ":*")
        prefix = pattern[1:end-2]
        return origin == prefix || startswith(origin, prefix * ":")
    end
    return false
end

function _validate_ws_origin(
    origin::AbstractString,
    host::AbstractString,
    allowed_origins::Vector{String},
)::Union{String, Nothing}
    isempty(origin) && return "Origin header required"
    for pattern in allowed_origins
        _origin_matches_pattern(origin, pattern) && return nothing
    end
    isempty(host) && return "Origin not allowed"
    uri = try
        HTTP.URI(origin)
    catch
        return "Origin not allowed"
    end
    origin_netloc = isempty(uri.port) ? uri.host : "$(uri.host):$(uri.port)"
    lowercase(origin_netloc) == lowercase(host) && return nothing
    return "Origin not allowed"
end

function validate_websocket_callback_request(callback_id::Symbol, app::DashApp)
    get_setting(app, :websocket_callbacks) && return nothing
    cb = get(app.callbacks, callback_id, nothing)
    if isnothing(cb) || !is_websocket(cb)
        throw(WebSocketCallbackError(
            "Callback '$(callback_id)' received via WebSocket but does not have " *
            "websocket=true. Either enable websocket_callbacks=true globally " *
            "or add websocket=true to this callback."
        ))
    end
    return nothing
end

# --- Outbound sender loop with batching (matches dash/backends/ws.py) --------

function _send_ws_batch!(ws, messages::Vector{String})::Bool
    isempty(messages) && return true
    try
        if length(messages) == 1
            HTTP.WebSockets.send(ws, messages[1])
        else
            HTTP.WebSockets.send(ws, "[" * join(messages, ",") * "]")
        end
        return true
    catch
        return false
    end
end

function _run_ws_sender(ws, outbound::Channel{String}, batch_delay::Float64)
    messages = String[]
    flush_timer = Ref{Union{Nothing, Timer}}(nothing)

    cancel_timer! = () -> begin
        t = flush_timer[]
        if !isnothing(t)
            close(t)
            flush_timer[] = nothing
        end
    end

    schedule_flush! = () -> begin
        if isnothing(flush_timer[]) && batch_delay > 0
            flush_timer[] = Timer(batch_delay) do _
                if isopen(outbound)
                    try
                        put!(outbound, _WS_FLUSH_SIGNAL)
                    catch
                    end
                end
            end
        end
    end

    try
        for msg in outbound
            if msg == _WS_SHUTDOWN_SIGNAL
                cancel_timer!()
                _send_ws_batch!(ws, messages)
                empty!(messages)
                return nothing
            elseif msg == _WS_FLUSH_SIGNAL
                cancel_timer!()
                ok = _send_ws_batch!(ws, messages)
                empty!(messages)
                ok || return nothing
            elseif batch_delay <= 0
                try
                    HTTP.WebSockets.send(ws, msg)
                catch
                    return nothing
                end
            else
                push!(messages, msg)
                schedule_flush!()
            end
        end
    finally
        cancel_timer!()
    end
    return nothing
end

# --- WebSocket connection handler --------------------------------------------

function _handle_ws_upgrade!(stream::HTTP.Stream, app::DashApp)
    req = stream.message
    origin = HTTP.header(req, "Origin", "")
    host = HTTP.header(req, "Host", "")
    origin_err = _validate_ws_origin(origin, host, get_setting(app, :websocket_allowed_origins))
    if !isnothing(origin_err)
        HTTP.closeread(stream)
        HTTP.setstatus(stream, 403)
        HTTP.setheader(stream, "Content-Type" => "text/plain")
        HTTP.setheader(stream, "Content-Length" => string(sizeof(origin_err)))
        HTTP.setheader(stream, "Connection" => "close")
        HTTP.startwrite(stream)
        write(stream, origin_err)
        return nothing
    end

    HTTP.WebSockets.upgrade(stream; suppress_close_error = true) do ws
        handle_websocket_connection(ws, app, req)
    end
    return nothing
end

function _execute_ws_callback_request!(
    app::DashApp,
    upgrade_request::HTTP.Request,
    outbound::Channel{String},
    pending_get_props::Dict{String, Channel{Any}},
    pending_lock::ReentrantLock,
    shutdown_event::Threads.Atomic{Bool},
    request_id::String,
    renderer_id::String,
    payload,
    cancel_flag::Threads.Atomic{Bool},
)
    raw_output = get(payload, :output, nothing)
    if isnothing(raw_output)
        _queue_ws_json!(outbound, shutdown_event, (
            type = "callback_response",
            rendererId = renderer_id,
            requestId = request_id,
            payload = (status = "error", message = "Missing callback output in WebSocket request."),
        ); flush = true)
        return nothing
    end
    output = Symbol(raw_output)

    try
        validate_websocket_callback_request(output, app)
    catch err
        _queue_ws_json!(outbound, shutdown_event, (
            type = "callback_response",
            rendererId = renderer_id,
            requestId = request_id,
            payload = (status = "error", message = sprint(showerror, err)),
        ); flush = true)
        return nothing
    end

    cb = get(app.callbacks, output, nothing)
    if isnothing(cb)
        _queue_ws_json!(outbound, shutdown_event, (
            type = "callback_response",
            rendererId = renderer_id,
            requestId = request_id,
            payload = (status = "error", message = "Callback '$(output)' not found."),
        ); flush = true)
        return nothing
    end

    inputs = get(payload, :inputs, Any[])
    cb_state = get(payload, :state, Any[])
    changedProps = get(payload, :changedPropIds, Any[])
    outputs_list = _prepare_callback_outputs(cb, payload)

    context = CallbackContext(HTTP.Response(200), outputs_list, inputs, cb_state, changedProps; request = upgrade_request)
    ws_cb = DashWebsocketCallback(renderer_id, outbound, pending_get_props, pending_lock, shutdown_event)

    if is_stream(cb)
        terminal_sent = Ref(false)
        try
            _run_stream_callback(app, cb, output, outputs_list, inputs, cb_state, context, frame -> begin
                (shutdown_event[] || cancel_flag[]) && return false
                if get(frame, :done, false) === true
                    terminal_sent[] = true
                    err_info = get(frame, :error, nothing)
                    resp_payload = if !isnothing(err_info)
                        (status = "error", message = String(get(err_info, :message, "")))
                    else
                        (status = "ok", stream = true, done = true)
                    end
                    _queue_ws_json!(outbound, shutdown_event, (
                        type = "callback_response",
                        rendererId = renderer_id,
                        requestId = request_id,
                        payload = resp_payload,
                    ); flush = true)
                    return true
                end
                _queue_ws_json!(outbound, shutdown_event, (
                    type = "callback_response",
                    rendererId = renderer_id,
                    requestId = request_id,
                    payload = (status = "ok", stream = true, data = frame),
                ); flush = true)
                return true
            end, cancel_flag; ws_cb = ws_cb)

            if !terminal_sent[] && !shutdown_event[]
                _queue_ws_json!(outbound, shutdown_event, (
                    type = "callback_response",
                    rendererId = renderer_id,
                    requestId = request_id,
                    payload = (status = "ok", stream = true, done = true),
                ); flush = true)
            end
        catch err
            if !shutdown_event[]
                resp_payload = (err isa PreventUpdate || err isa WebsocketDisconnected) ?
                    (status = "prevent_update",) :
                    (status = "error", message = sprint(showerror, err))
                _queue_ws_json!(outbound, shutdown_event, (
                    type = "callback_response",
                    rendererId = renderer_id,
                    requestId = request_id,
                    payload = resp_payload,
                ); flush = true)
            end
        end
        return nothing
    end

    resp_payload = try
        cb_result = with_callback_context(context) do
            with_websocket_context(ws_cb) do
                process_callback_call(app, output, outputs_list, inputs, cb_state)
            end
        end
        (status = "ok", data = cb_result)
    catch err
        if err isa PreventUpdate || err isa WebsocketDisconnected
            (status = "prevent_update",)
        else
            @error "Error executing WebSocket callback" exception = (err, catch_backtrace())
            (status = "error", message = sprint(showerror, err))
        end
    end

    if !shutdown_event[]
        _queue_ws_json!(outbound, shutdown_event, (
            type = "callback_response",
            rendererId = renderer_id,
            requestId = request_id,
            payload = resp_payload,
        ); flush = true)
    end
    return nothing
end

# Remember a running callback so a disconnect can stop it, and forget the finished ones.
function _track_ws_callback!(active::Vector{Tuple{Task, Threads.Atomic{Bool}}}, task::Task, cancel_flag)
    push!(active, (task, cancel_flag))
    filter!(((t, _),) -> !istaskdone(t), active)
    return nothing
end

function handle_websocket_connection(ws, app::DashApp, upgrade_request::HTTP.Request)
    outbound = Channel{String}(256)
    pending_get_props = Dict{String, Channel{Any}}()
    pending_lock = ReentrantLock()
    shutdown_event = Threads.Atomic{Bool}(false)
    active_callbacks = Tuple{Task, Threads.Atomic{Bool}}[]
    tasks_lock = ReentrantLock()

    batch_delay = get_setting(app, :websocket_batch_delay)
    sender_task = @async _run_ws_sender(ws, outbound, batch_delay)

    try
        for raw_msg in ws
            text = raw_msg isa AbstractVector{UInt8} ? String(raw_msg) : String(raw_msg)
            isempty(text) && continue
            message = try
                JSON3.read(text)
            catch
                continue
            end

            msg_type = String(get(message, :type, ""))

            if msg_type == "heartbeat"
                _queue_ws_raw!(outbound, shutdown_event, """{"type":"heartbeat_ack"}""")
                _queue_ws_raw!(outbound, shutdown_event, _WS_FLUSH_SIGNAL)
            elseif msg_type == "get_props_response"
                req_id = String(get(message, :requestId, ""))
                resp_ch = lock(pending_lock) do
                    get(pending_get_props, req_id, nothing)
                end
                if !isnothing(resp_ch) && isopen(resp_ch)
                    try
                        put!(resp_ch, get(message, :payload, nothing))
                    catch
                    end
                end
            elseif msg_type == "callback_request"
                request_id = String(get(message, :requestId, ""))
                renderer_id = String(get(message, :rendererId, ""))
                payload = get(message, :payload, Dict{Symbol, Any}())
                cancel_flag = Threads.Atomic{Bool}(false)

                t = Threads.@spawn try
                    _execute_ws_callback_request!(
                        app,
                        upgrade_request,
                        outbound,
                        pending_get_props,
                        pending_lock,
                        shutdown_event,
                        request_id,
                        renderer_id,
                        payload,
                        cancel_flag,
                    )
                catch err
                    # E.g. a result that cannot be serialized. Always answer: the renderer waits.
                    @error "Error answering WebSocket callback" exception = (err, catch_backtrace())
                    _queue_ws_json!(outbound, shutdown_event, (
                        type = "callback_response",
                        rendererId = renderer_id,
                        requestId = request_id,
                        payload = (status = "error", message = sprint(showerror, err)),
                    ); flush = true)
                end
                lock(tasks_lock) do
                    _track_ws_callback!(active_callbacks, t, cancel_flag)
                end
            end
        end
    catch err
        # Normal disconnect / EOF
        if !(err isa EOFError || err isa HTTP.WebSockets.WebSocketError || err isa Base.IOError)
            @debug "WebSocket read loop ended with error" exception = (err, catch_backtrace())
        end
    finally
        shutdown_event[] = true

        # Signal all running streams on this connection to stop
        lock(tasks_lock) do
            for (_, flag) in active_callbacks
                flag[] = true
            end
        end

        # Unblock any waiting ws_get_prop calls
        lock(pending_lock) do
            for (_, ch) in pending_get_props
                if isopen(ch)
                    try
                        put!(ch, _WS_DISCONNECTED)
                    catch
                    end
                end
            end
            empty!(pending_get_props)
        end

        # Shut down sender cleanly
        if isopen(outbound)
            try
                put!(outbound, _WS_SHUTDOWN_SIGNAL)
            catch
            end
            close(outbound)
        end
        try
            wait(sender_task)
        catch
        end
    end
    return nothing
end
