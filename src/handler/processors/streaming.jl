const STREAM_MIMETYPE = "application/x-ndjson"
const STREAM_HEADERS = Pair{String, String}[
    "Content-Type" => STREAM_MIMETYPE,
    "X-Accel-Buffering" => "no",
    "Cache-Control" => "no-cache",
]
const KEEPALIVE_LINE = "\n"

const _SIGN_SEP = '~'
const _END_SCOPE = "end"
const _DOWNLINK_ID_RE = r"^[A-Za-z0-9_-]{1,64}$"

const _STREAM_DOWNLINK_GRACE = 10.0
const _STREAM_TOPIC_TTL = 300.0
const _STREAM_CLEANUP_INTERVAL = 1.0
const _STREAM_MAX_BUFFER = 2048
# How long a stream waits for its own browser to read before that downlink is dropped.
const _STREAM_SLOW_CLIENT_GRACE = 5.0
const _STREAM_SLOW_CLIENT_POLL = 0.005

const _STREAM_ACK_JSON = """{"multi":true,"stream":true}"""
const _STREAM_CANCEL_ACK_JSON = """{"multi":true,"stream":true,"cancelled":true}"""
const _STREAM_RESET_LINE = """{"reset":true}\n"""

struct _StreamCancelled <: Exception end

struct _StreamEmit{F}
    fn::F
end
(e::_StreamEmit)(value) = e.fn(value)
(e::_StreamEmit)() = e.fn(nothing)

# --- HMAC-SHA256 end_id signing (matches dash/_callback_signing.py) ----------

function _hmac_sha256_hex(secret::Vector{UInt8}, scope::AbstractString, value::AbstractString)::String
    msg = Vector{UInt8}(string(scope, '\0', value))
    return bytes2hex(SHA.hmac_sha256(secret, msg))
end

function _constant_time_eq(a::AbstractString, b::AbstractString)::Bool
    ba = codeunits(a)
    bb = codeunits(b)
    length(ba) == length(bb) || return false
    diff = UInt8(0)
    @inbounds for i in eachindex(ba, bb)
        diff |= ba[i] ⊻ bb[i]
    end
    return diff == 0x00
end

function _sign_token(secret::Vector{UInt8}, scope::AbstractString, value::AbstractString)::String
    return string(value, _SIGN_SEP, _hmac_sha256_hex(secret, scope, value))
end

function _unsign_token(secret::Vector{UInt8}, scope::AbstractString, signed::Union{Nothing, AbstractString})
    (isnothing(signed) || isempty(signed)) && return nothing
    idx = findlast(==(_SIGN_SEP), signed)
    isnothing(idx) && return nothing
    value = signed[1:prevind(signed, idx)]
    mac = signed[nextind(signed, idx):end]
    expected = _hmac_sha256_hex(secret, scope, value)
    return _constant_time_eq(mac, expected) ? String(value) : nothing
end

function _mint_end_id(app::DashApp)::String
    raw = replace(string(UUIDs.uuid4()), "-" => "")[1:24]
    return _sign_token(app.signing_secret, _END_SCOPE, raw)
end

"""
    get_stream_connection_id(app::DashApp, request::HTTP.Request) -> Union{String, Nothing}

Verify the signed `endId` query parameter (and optional `downlinkId`) on `request`
and return the canonical streaming connection id (`"<end_id>"` or `"<end_id>:<downlinkId>"`),
or `nothing` if missing or forged.
"""
function get_stream_connection_id(app::DashApp, request::HTTP.Request)
    end_token = _query_param_first(request.target, "endId")
    end_id = _unsign_token(app.signing_secret, _END_SCOPE, end_token)
    isnothing(end_id) && return nothing

    downlink_id = _query_param_first(request.target, "downlinkId")
    if isnothing(downlink_id) || isempty(downlink_id)
        return end_id
    end
    occursin(_DOWNLINK_ID_RE, downlink_id) || return nothing
    return "$(end_id):$(downlink_id)"
end

function _worker_url(app::DashApp, relative_path::AbstractString)::String
    renderer_pkg = get_dash_renderer_pkg(main_registry())
    full_path = joinpath(renderer_pkg.path, relative_path)
    mtime = isfile(full_path) ? trunc(Int64, stat(full_path).mtime) : Int64(0)
    version = string(_metadata.dash["version"])
    fp = build_fingerprint(relative_path, version, mtime)
    return string(get_setting(app, :requests_pathname_prefix), "_dash-component-suites/dash/", fp)
end

function _keepalive_seconds(app::DashApp)::Union{Float64, Nothing}
    ms = get_setting(app, :stream_keepalive_interval)
    (isnothing(ms) || ms <= 0) && return nothing
    return ms / 1000.0
end

# --- In-process StreamHub (matches dash/_stream_hub.py) ----------------------

mutable struct _StreamTopic
    buffer::Vector{Tuple{Int, String}}
    first_seq::Int
    next_seq::Int
    subscribers::Set{Channel{Tuple{Int, String}}}
    last_activity::Float64
    _StreamTopic() = new(Tuple{Int, String}[], 1, 1, Set{Channel{Tuple{Int, String}}}(), time())
end

mutable struct _DownlinkRecord
    open::Bool
    at::Float64
    token::String
    opened::Float64
end

mutable struct StreamHub
    lock::ReentrantLock
    topics::Dict{String, _StreamTopic}
    downlinks::Dict{String, _DownlinkRecord}
    cancelled::Dict{Tuple{String, String}, Float64}
    active_pumps::Dict{Tuple{String, String}, Tuple{Threads.Atomic{Bool}, Task}}
    shutdown::Threads.Atomic{Bool}
    last_cleanup::Float64
    function StreamHub()
        return new(
            ReentrantLock(),
            Dict{String, _StreamTopic}(),
            Dict{String, _DownlinkRecord}(),
            Dict{Tuple{String, String}, Float64}(),
            Dict{Tuple{String, String}, Tuple{Threads.Atomic{Bool}, Task}}(),
            Threads.Atomic{Bool}(false),
            0.0,
        )
    end
end

function _get_stream_hub(app::DashApp)::StreamHub
    hub = getfield(app, :stream_hub)
    if isnothing(hub)
        hub = StreamHub()
        setfield!(app, :stream_hub, hub)
    end
    return hub::StreamHub
end

_page_id_from_conn(connection_id::AbstractString) = String(first(split(connection_id, ':'; limit = 2)))

"""
Forget pages that left and cancellations that no longer matter. Callers must hold `hub.lock`.

Dropping them changes no decision: a closed downlink counts as gone after
`_STREAM_DOWNLINK_GRACE`, and a cancellation is copied to the pump's own flag.
"""
function _cleanup_stale!(hub::StreamHub, now::Float64)
    (now - hub.last_cleanup) < _STREAM_CLEANUP_INTERVAL && return nothing
    hub.last_cleanup = now
    filter!(((_, topic),) -> !isempty(topic.subscribers) || (now - topic.last_activity) <= _STREAM_TOPIC_TTL, hub.topics)
    filter!(((_, rec),) -> rec.open || (now - rec.at) <= _STREAM_TOPIC_TTL, hub.downlinks)
    filter!(((_, at),) -> (now - at) <= _STREAM_TOPIC_TTL, hub.cancelled)
    return nothing
end

_subscriber_full(sub::Channel) = Base.n_avail(sub) >= sub.sz_max

# Put without ever blocking; callers must hold `hub.lock`, which makes them the only producer.
function _offer!(sub::Channel{Tuple{Int, String}}, entry::Tuple{Int, String})::Bool
    (isopen(sub) && !_subscriber_full(sub)) || return false
    try
        put!(sub, entry)
        return true
    catch
        return false
    end
end

# Backpressure: let a slow browser catch up. Sleeps without `hub.lock`, so only this stream waits.
function _hub_wait_for_subscribers(hub::StreamHub, connection_id::String, request_id::String)
    deadline = time() + _STREAM_SLOW_CLIENT_GRACE
    while !hub.shutdown[] && time() < deadline
        waiting = lock(hub.lock) do
            haskey(hub.cancelled, (connection_id, request_id)) && return false
            topic = get(hub.topics, connection_id, nothing)
            return !isnothing(topic) && any(s -> isopen(s) && _subscriber_full(s), topic.subscribers)
        end
        waiting || return nothing
        sleep(_STREAM_SLOW_CLIENT_POLL)
    end
    return nothing
end

"""
Append `frame` to the connection's replay buffer and hand it to its open downlinks.

`hub.lock` is shared by every connection, so nothing may block while holding it. A downlink
that is still full after the grace period is closed instead: the renderer reconnects from its
cursor and the replay buffer fills the gap.
"""
function _hub_publish!(hub::StreamHub, connection_id::String, request_id::String, frame)
    _hub_wait_for_subscribers(hub, connection_id, request_id)
    lock(hub.lock) do
        now = time()
        topic = get!(hub.topics, connection_id) do
            _StreamTopic()
        end
        seq = topic.next_seq
        topic.next_seq += 1
        topic.last_activity = now

        line = dash_json((rid = request_id, frame = frame, seq = seq)) * "\n"
        push!(topic.buffer, (seq, line))
        if length(topic.buffer) > _STREAM_MAX_BUFFER
            overflow = length(topic.buffer) - _STREAM_MAX_BUFFER
            deleteat!(topic.buffer, 1:overflow)
            topic.first_seq = topic.buffer[1][1]
        end

        dead = [sub for sub in topic.subscribers if !_offer!(sub, (seq, line))]
        for sub in dead
            delete!(topic.subscribers, sub)
            close(sub)
        end
        _cleanup_stale!(hub, now)
        return seq
    end
end

function _hub_subscribe!(hub::StreamHub, connection_id::String, from_seq::Int)
    sub = Channel{Tuple{Int, String}}(512)
    token = replace(string(UUIDs.uuid4()), "-" => "")[1:16]
    page_id = _page_id_from_conn(connection_id)
    gap = false
    replay = Tuple{Int, String}[]

    lock(hub.lock) do
        now = time()
        hub.downlinks[page_id] = _DownlinkRecord(true, now, token, now)
        topic = get!(hub.topics, connection_id) do
            _StreamTopic()
        end
        topic.last_activity = now

        if from_seq > 0 && !isempty(topic.buffer) && from_seq < (topic.first_seq - 1)
            gap = true
        elseif from_seq > 0 && isempty(topic.buffer) && from_seq >= topic.next_seq
            # Cursor ahead of a fresh/reset topic (e.g. after restart)
            gap = true
        else
            for entry in topic.buffer
                if entry[1] > from_seq
                    push!(replay, entry)
                end
            end
            push!(topic.subscribers, sub)
        end
        _cleanup_stale!(hub, now)
    end

    return (sub = sub, token = token, replay = replay, gap = gap)
end

function _hub_unsubscribe!(hub::StreamHub, connection_id::String, sub::Channel{Tuple{Int, String}}, token::String)
    page_id = _page_id_from_conn(connection_id)
    lock(hub.lock) do
        topic = get(hub.topics, connection_id, nothing)
        if !isnothing(topic)
            delete!(topic.subscribers, sub)
            topic.last_activity = time()
        end
        rec = get(hub.downlinks, page_id, nothing)
        if !isnothing(rec) && rec.token == token
            rec.open = false
            rec.at = time()
        end
    end
    isopen(sub) && close(sub)
    return nothing
end

function _hub_cancel_stream!(hub::StreamHub, connection_id::String, request_id::String)
    key = (connection_id, request_id)
    lock(hub.lock) do
        now = time()
        hub.cancelled[key] = now
        entry = get(hub.active_pumps, key, nothing)
        if !isnothing(entry)
            entry[1][] = true
        end
        _cleanup_stale!(hub, now)
    end
    return nothing
end

function _hub_should_stop(hub::StreamHub, connection_id::String, request_id::String, started::Float64)::Bool
    hub.shutdown[] && return true
    key = (connection_id, request_id)
    page_id = _page_id_from_conn(connection_id)
    return lock(hub.lock) do
        haskey(hub.cancelled, key) && return true
        rec = get(hub.downlinks, page_id, nothing)
        if isnothing(rec)
            return (time() - started) > _STREAM_DOWNLINK_GRACE
        elseif rec.open
            return false
        else
            return (time() - max(rec.at, started)) > _STREAM_DOWNLINK_GRACE
        end
    end
end

function shutdown_active_streams!(app::DashApp)
    hub = getfield(app, :stream_hub)
    isnothing(hub) && return nothing
    hub.shutdown[] = true
    subs = Channel{Tuple{Int, String}}[]
    lock(hub.lock) do
        for (_, (cancel_flag, _)) in hub.active_pumps
            cancel_flag[] = true
        end
        for topic in values(hub.topics)
            append!(subs, topic.subscribers)
            empty!(topic.subscribers)
        end
    end
    for sub in subs
        isopen(sub) && close(sub)
    end
    return nothing
end

# --- Streaming callback frame builder & runner -------------------------------

function _build_stream_frame(
    cb::Callback,
    callback_id::Symbol,
    outputs_list,
    output_value,
    context::CallbackContext,
)
    no_out = has_no_output(cb)
    out_dict = Dict{String, Any}()

    if !no_out
        if !(output_value isa NoUpdate)
            res_vector = is_multi_out(cb) ? output_value : _single_element_vect(output_value)
            validate_callback_return(outputs_list, res_vector, callback_id)
            _push_to_res!(out_dict, res_vector, outputs_list)
        end
    else
        if !isnothing(output_value) && !(output_value isa NoUpdate)
            throw(InvalidCallbackReturnValue(
                "No-output callback received return value: $(output_value)"
            ))
        end
    end

    side_update = take_updated_props!(context)
    if isempty(out_dict) && isempty(side_update)
        return nothing
    end

    frame = Dict{Symbol, Any}(:multi => true, :response => out_dict)
    if !isempty(side_update)
        frame[:sideUpdate] = side_update
    end
    return frame
end

function _stream_error_frame(err)
    msg = sprint(showerror, err)
    isempty(msg) && (msg = repr(err))
    return Dict{Symbol, Any}(
        :done => true,
        :error => Dict{Symbol, Any}(:message => msg),
    )
end

function _serialize_stream_frame(frame)::Tuple{String, Bool}
    try
        return (dash_json(frame) * "\n", false)
    catch err
        @error "Failed to serialize streamed callback frame" exception = (err, catch_backtrace())
        err_frame = Dict{Symbol, Any}(
            :done => true,
            :error => Dict{Symbol, Any}(
                :message => "Non-serializable value in streamed callback output: $(sprint(showerror, err))"
            ),
        )
        return (JSON3.write(err_frame) * "\n", true)
    end
end

"""
Run a `stream = true` callback, passing `emit_frame(frame::Dict{Symbol, Any}) -> Bool`
for each output frame and terminal `{"done": true}` (or error) frame.
"""
function _run_stream_callback(
    app::DashApp,
    cb::Callback,
    callback_id::Symbol,
    outputs_list,
    inputs,
    cb_state,
    context::CallbackContext,
    emit_frame,
    cancel_flag::Threads.Atomic{Bool};
    ws_cb = nothing,
)
    args = make_args(inputs, cb_state)
    error_handler = _resolve_error_handler(app, cb)

    emit = _StreamEmit() do val
        cancel_flag[] && throw(_StreamCancelled())
        frame = _build_stream_frame(cb, callback_id, outputs_list, val, context)
        if !isnothing(frame)
            ok = emit_frame(frame)
            if ok === false
                cancel_flag[] = true
                throw(_StreamCancelled())
            end
        end
        return nothing
    end

    run_body = () -> begin
        try
            cb.func(emit, args...)
        catch err
            if err isa _StreamCancelled
                return :cancelled
            elseif err isa PreventUpdate
                return :prevent
            else
                if !isnothing(error_handler)
                    handled = error_handler(err)
                    if !isnothing(handled)
                        frame = _build_stream_frame(cb, callback_id, outputs_list, handled, context)
                        !isnothing(frame) && emit_frame(frame)
                    end
                    return :handled_error
                else
                    emit_frame(_stream_error_frame(err))
                    return :error
                end
            end
        end
        return :ok
    end

    status = with_callback_context(context) do
        if isnothing(ws_cb)
            run_body()
        else
            with_websocket_context(ws_cb) do
                run_body()
            end
        end
    end

    if status === :error || status === :cancelled
        return status
    end

    remaining = take_updated_props!(context)
    if !isempty(remaining)
        emit_frame(Dict{Symbol, Any}(:multi => true, :sideUpdate => remaining))
    end
    emit_frame(Dict{Symbol, Any}(:done => true))
    return status
end

# --- Direct NDJSON streaming (live HTTP.Stream & buffered HTTP.Response) -----

function _prepare_callback_outputs(cb::Callback, params)
    if has_no_output(cb)
        return Any[]
    end
    is_multi = is_multi_out(cb)
    raw_outputs = get(params, :outputs, nothing)
    if isnothing(raw_outputs)
        return outputs_to_vector(split_callback_id(params[:output]), is_multi)
    end
    return outputs_to_vector(raw_outputs, is_multi)
end

function _buffer_direct_stream(
    app::DashApp,
    cb::Callback,
    output::Symbol,
    outputs_list,
    inputs,
    cb_state,
    changedProps,
    request::HTTP.Request,
)
    io = IOBuffer()
    cancel_flag = Threads.Atomic{Bool}(false)
    response = HTTP.Response(200, copy(STREAM_HEADERS))
    context = CallbackContext(response, outputs_list, inputs, cb_state, changedProps; request = request)
    _run_stream_callback(app, cb, output, outputs_list, inputs, cb_state, context, frame -> begin
        line, fatal = _serialize_stream_frame(frame)
        write(io, line)
        return !fatal
    end, cancel_flag)
    response.body = take!(io)
    return response
end

function _serve_direct_stream_http!(
    stream::HTTP.Stream,
    request::HTTP.Request,
    app::DashApp,
    cb::Callback,
    output::Symbol,
    outputs_list,
    inputs,
    cb_state,
    changedProps,
)
    HTTP.setstatus(stream, 200)
    for (k, v) in STREAM_HEADERS
        HTTP.setheader(stream, k => v)
    end
    HTTP.startwrite(stream)

    cancel_flag = Threads.Atomic{Bool}(false)
    events = Channel{Tuple{Symbol, String}}(16)
    keepalive_s = _keepalive_seconds(app)
    last_activity = Ref(time())
    finished = Threads.Atomic{Bool}(false)
    hub = _get_stream_hub(app)

    context = CallbackContext(stream.message.response, outputs_list, inputs, cb_state, changedProps; request = request)

    producer = Threads.@spawn begin
        try
            _run_stream_callback(app, cb, output, outputs_list, inputs, cb_state, context, frame -> begin
                (cancel_flag[] || hub.shutdown[]) && return false
                line, fatal = _serialize_stream_frame(frame)
                try
                    put!(events, (:line, line))
                catch
                    return false
                end
                return !fatal
            end, cancel_flag)
        finally
            finished[] = true
            isopen(events) && close(events)
        end
    end

    keepalive_task = if !isnothing(keepalive_s)
        @async begin
            poll = min(keepalive_s, 0.25)
            while !finished[] && !cancel_flag[] && !hub.shutdown[] && isopen(events)
                sleep(poll)
                if !finished[] && !cancel_flag[] && !hub.shutdown[] && isopen(events)
                    if (time() - last_activity[]) >= keepalive_s
                        try
                            put!(events, (:keepalive, KEEPALIVE_LINE))
                            last_activity[] = time()
                        catch
                            break
                        end
                    end
                end
            end
        end
    else
        nothing
    end

    try
        for (kind, line) in events
            hub.shutdown[] && break
            try
                write(stream, line)
                flush(stream)
                last_activity[] = time()
            catch
                cancel_flag[] = true
                break
            end
        end
    finally
        cancel_flag[] = true
        finished[] = true
        isopen(events) && close(events)
        try
            wait(producer)
        catch
        end
        if !isnothing(keepalive_task)
            try
                wait(keepalive_task)
            catch
            end
        end
    end
    return nothing
end

# --- Multiplexed streaming handlers (uplink, downlink, cancel) ---------------

function _handle_stream_uplink!(
    app::DashApp,
    cb::Callback,
    output::Symbol,
    outputs_list,
    inputs,
    cb_state,
    changedProps,
    request::HTTP.Request,
    request_id::String,
)::HTTP.Response
    if !get_setting(app, :stream_multiplexed)
        return HTTP.Response(403)
    end
    connection_id = get_stream_connection_id(app, request)
    isnothing(connection_id) && return HTTP.Response(403)

    hub = _get_stream_hub(app)
    cancel_flag = Threads.Atomic{Bool}(false)
    key = (connection_id, request_id)
    started = time()
    context = CallbackContext(HTTP.Response(200), outputs_list, inputs, cb_state, changedProps; request = request)

    function pump()
        completed = false
        try
            _run_stream_callback(app, cb, output, outputs_list, inputs, cb_state, context, frame -> begin
                if cancel_flag[] || _hub_should_stop(hub, connection_id, request_id, started)
                    cancel_flag[] = true
                    return false
                end
                _hub_publish!(hub, connection_id, request_id, frame)
                if get(frame, :done, false) === true
                    completed = true
                end
                return true
            end, cancel_flag)
        catch err
            @error "Streaming callback pump failed" exception = (err, catch_backtrace())
            if !completed
                completed = true
                _hub_publish!(hub, connection_id, request_id, _stream_error_frame(err))
            end
        finally
            if !completed
                terminal = hub.shutdown[] ?
                    Dict{Symbol, Any}(
                        :done => true,
                        :error => Dict{Symbol, Any}(:message => "Streaming callback interrupted: the server shut down while it was running"),
                    ) :
                    Dict{Symbol, Any}(:done => true)
                _hub_publish!(hub, connection_id, request_id, terminal)
            end
            lock(hub.lock) do
                delete!(hub.active_pumps, key)
                delete!(hub.cancelled, key)
            end
        end
    end

    # Register before the pump can finish: its cleanup needs this lock.
    lock(hub.lock) do
        haskey(hub.cancelled, key) && (cancel_flag[] = true)
        hub.active_pumps[key] = (cancel_flag, Threads.@spawn pump())
    end

    return HTTP.Response(200, ["Content-Type" => "application/json"], Vector{UInt8}(_STREAM_ACK_JSON))
end

function _handle_stream_cancel!(app::DashApp, request::HTTP.Request, request_id::String)::HTTP.Response
    if !get_setting(app, :stream_multiplexed)
        return HTTP.Response(403)
    end
    connection_id = get_stream_connection_id(app, request)
    isnothing(connection_id) && return HTTP.Response(403)

    hub = _get_stream_hub(app)
    _hub_cancel_stream!(hub, connection_id, request_id)
    return HTTP.Response(200, ["Content-Type" => "application/json"], Vector{UInt8}(_STREAM_CANCEL_ACK_JSON))
end

function _serve_stream_downlink!(stream::HTTP.Stream, request::HTTP.Request, app::DashApp, from_seq::Int)
    if !get_setting(app, :stream_multiplexed)
        HTTP.setstatus(stream, 403)
        HTTP.startwrite(stream)
        return nothing
    end
    connection_id = get_stream_connection_id(app, request)
    if isnothing(connection_id)
        HTTP.setstatus(stream, 403)
        HTTP.startwrite(stream)
        return nothing
    end

    HTTP.setstatus(stream, 200)
    for (k, v) in STREAM_HEADERS
        HTTP.setheader(stream, k => v)
    end
    # Throws if the browser already left, so subscribe afterwards: nothing would unsubscribe.
    HTTP.startwrite(stream)

    hub = _get_stream_hub(app)
    sub_info = _hub_subscribe!(hub, connection_id, from_seq)

    if sub_info.gap
        try
            write(stream, _STREAM_RESET_LINE)
            flush(stream)
        catch
        end
        _hub_unsubscribe!(hub, connection_id, sub_info.sub, sub_info.token)
        return nothing
    end

    last_seq = from_seq
    last_activity = Ref(time())
    closed_flag = Threads.Atomic{Bool}(false)
    keepalive_s = _keepalive_seconds(app)

    keepalive_task = @async begin
        poll = isnothing(keepalive_s) ? 0.25 : min(keepalive_s, 0.25)
        while !closed_flag[] && !hub.shutdown[] && isopen(sub_info.sub)
            sleep(poll)
            if !isopen(stream.stream)
                isopen(sub_info.sub) && close(sub_info.sub)
                break
            end
            if !isnothing(keepalive_s) && !closed_flag[] && !hub.shutdown[] && isopen(sub_info.sub)
                if (time() - last_activity[]) >= keepalive_s
                    # A full queue already has data to send, so skipping the keepalive is fine.
                    lock(() -> _offer!(sub_info.sub, (0, KEEPALIVE_LINE)), hub.lock)
                    last_activity[] = time()
                end
            end
        end
    end

    try
        for (seq, line) in sub_info.replay
            write(stream, line)
            flush(stream)
            last_seq = seq
            last_activity[] = time()
        end

        for (seq, line) in sub_info.sub
            hub.shutdown[] && break
            if seq == 0
                write(stream, line)
                flush(stream)
                last_activity[] = time()
            elseif seq > last_seq
                write(stream, line)
                flush(stream)
                last_seq = seq
                last_activity[] = time()
            end
        end
    catch
        # Client disconnected or stream closed
    finally
        closed_flag[] = true
        _hub_unsubscribe!(hub, connection_id, sub_info.sub, sub_info.token)
        if !isnothing(keepalive_task)
            try
                wait(keepalive_task)
            catch
            end
        end
    end
    return nothing
end

"""
Inspect a `POST <routes_pathname_prefix>_dash-update-component` request on a live
`HTTP.Stream` and handle it directly when it requires a live NDJSON stream
(`streamDownlink` or a direct non-multiplexed `stream = true` callback).
Returns `true` if handled, or `false` to fall through to the standard handler.
"""
function _try_handle_stream_http!(stream::HTTP.Stream, request::HTTP.Request, app::DashApp)::Bool
    params = try
        _read_callback_body(request)
    catch
        # Let standard callback handler report 400 / 500 consistently
        return false
    end

    downlink = get(params, :streamDownlink, nothing)
    if !isnothing(downlink)
        from_val = get(downlink, :from, 0)
        from_seq = isnothing(from_val) ? 0 : Int(from_val)
        _serve_stream_downlink!(stream, request, app, from_seq)
        return true
    end

    # streamCancel and streamConnection uplinks return quick JSON acks via normal handler
    !isnothing(get(params, :streamCancel, nothing)) && return false
    !isnothing(get(params, :streamConnection, nothing)) && return false

    raw_output = get(params, :output, nothing)
    isnothing(raw_output) && return false
    output = Symbol(raw_output)
    cb = get(app.callbacks, output, nothing)
    (isnothing(cb) || !is_stream(cb)) && return false

    inputs = get(params, :inputs, Any[])
    cb_state = get(params, :state, Any[])
    changedProps = get(params, :changedPropIds, Any[])
    outputs_list = _prepare_callback_outputs(cb, params)
    _serve_direct_stream_http!(stream, request, app, cb, output, outputs_list, inputs, cb_state, changedProps)
    return true
end
