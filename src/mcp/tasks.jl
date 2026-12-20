# MCP tasks/* lifecycle for background callbacks (mirrors dash/mcp/tasks/tasks.py).

import Base64

function _mcp_b64url_encode(s::AbstractString)::String
    raw = Base64.base64encode(Vector{UInt8}(s))
    return replace(replace(rstrip(raw, '='), '+' => '-'), '/' => '_')
end

function _mcp_b64url_decode(s::AbstractString)::Union{Nothing, String}
    try
        padded = replace(replace(String(s), '-' => '+'), '_' => '/')
        rem = mod(length(padded), 4)
        if rem == 2
            padded *= "=="
        elseif rem == 3
            padded *= "="
        elseif rem == 1
            return nothing
        end
        return String(Base64.base64decode(padded))
    catch
        return nothing
    end
end

function _mcp_sign_token(secret::AbstractString, scope::AbstractString, val::AbstractString)::String
    encoded = _mcp_b64url_encode(val)
    mac = bytes2hex(SHA.hmac_sha256(Vector{UInt8}(secret), Vector{UInt8}("$(scope):$(encoded)")))[1:32]
    return "$(encoded).$(mac)"
end

function _mcp_unsign_token(secret::AbstractString, scope::AbstractString, token::AbstractString)::Union{Nothing, String}
    parts = split(token, '.'; limit = 2)
    length(parts) == 2 || return nothing
    encoded, provided_mac = parts[1], parts[2]
    expected_mac = bytes2hex(SHA.hmac_sha256(Vector{UInt8}(secret), Vector{UInt8}("$(scope):$(encoded)")))[1:32]
    provided_mac == expected_mac || return nothing
    return _mcp_b64url_decode(encoded)
end

function _mcp_parse_task_id(state::MCPAppState, task_id::AbstractString)
    parts = split(String(task_id), ':')
    length(parts) == 4 || throw(MCPError("Malformed taskId: $(repr(task_id))"))
    tool_name = String(parts[1])
    signed_job = parts[2]
    signed_cache_key = parts[3]
    created_epoch = try
        parse(Int64, parts[4])
    catch
        throw(MCPError("Malformed taskId: $(repr(task_id))"))
    end

    job_id = _mcp_unsign_token(state.signing_secret, "job", signed_job)
    cache_key = _mcp_unsign_token(state.signing_secret, "cache", signed_cache_key)
    if isnothing(job_id) || isnothing(cache_key)
        throw(MCPError("Invalid taskId: $(repr(task_id))"))
    end
    return (
        tool_name = tool_name,
        job_id = job_id,
        cache_key = cache_key,
        created_at = _mcp_utc_iso8601(created_epoch),
    )
end

function mcp_create_task(
    state::MCPAppState,
    dispatch_response::AbstractDict,
    adapter::MCPCallbackAdapter,
)::Dict{String, Any}
    cache_key = String(dispatch_response["cacheKey"])
    job_id = string(dispatch_response["job"])
    now_epoch = floor(Int64, time())
    now_iso = _mcp_utc_iso8601(now_epoch)

    signed_job = _mcp_sign_token(state.signing_secret, "job", job_id)
    signed_cache = _mcp_sign_token(state.signing_secret, "cache", cache_key)
    task_id = "$(adapter.tool_name):$(signed_job):$(signed_cache):$(now_epoch)"

    interval = isnothing(adapter.cb.background) ? 1000 : adapter.cb.background.interval

    task_obj = Dict{String, Any}(
        "taskId" => task_id,
        "status" => "working",
        "createdAt" => now_iso,
        "lastUpdatedAt" => now_iso,
        "pollInterval" => interval,
    )
    return Dict{String, Any}("task" => task_obj)
end

function mcp_task_result_to_tool_result(create_task_result::Dict{String, Any})::Dict{String, Any}
    task = create_task_result["task"]
    payload = Dict{String, Any}(
        "taskId" => task["taskId"],
        "status" => task["status"],
        "pollInterval" => get(task, "pollInterval", 1000),
        "message" => "This is a long-running background callback. Call the get_background_task_result tool with this taskId to poll for the result.",
    )
    return Dict{String, Any}(
        "content" => Any[
            Dict{String, Any}("type" => "text", "text" => JSON3.write(payload)),
        ],
        "isError" => false,
    )
end

function mcp_get_task(
    app::DashApp,
    state::MCPAppState,
    cbmap::MCPCallbackMap,
    task_id::AbstractString,
)::Dict{String, Any}
    parsed = _mcp_parse_task_id(state, task_id)
    adapter = get(cbmap.by_tool_name, parsed.tool_name, nothing)
    now_iso = _mcp_utc_iso8601()

    if isnothing(adapter) || !is_background(adapter.cb)
        return Dict{String, Any}(
            "taskId" => String(task_id),
            "status" => "failed",
            "statusMessage" => "No background callback manager configured.",
            "createdAt" => parsed.created_at,
            "lastUpdatedAt" => now_iso,
        )
    end

    manager = _resolve_background_manager(app, adapter.cb.background)
    running = job_running(manager, parsed.job_id)
    ready = result_ready(manager, parsed.cache_key, parsed.job_id)
    progress = get_progress!(manager, parsed.cache_key, parsed.job_id)

    status = if ready
        "completed"
    elseif running
        "working"
    else
        "failed"
    end

    res = Dict{String, Any}(
        "taskId" => String(task_id),
        "status" => status,
        "createdAt" => parsed.created_at,
        "lastUpdatedAt" => now_iso,
        "pollInterval" => adapter.cb.background.interval,
    )
    if !isnothing(progress)
        res["statusMessage"] = string(progress)
    end
    if hasproperty(manager, :expire) && !isnothing(manager.expire)
        res["ttl"] = round(Int, manager.expire * 1000)
    end
    return res
end

function mcp_get_task_result(
    app::DashApp,
    state::MCPAppState,
    cbmap::MCPCallbackMap,
    task_id::AbstractString,
    request::HTTP.Request,
)::Dict{String, Any}
    parsed = _mcp_parse_task_id(state, task_id)
    adapter = get(cbmap.by_tool_name, parsed.tool_name, nothing)
    isnothing(adapter) && throw(MCPError("Task not found: $(parsed.tool_name)"))
    is_background(adapter.cb) || throw(MCPError("Callback $(parsed.tool_name) is not a background callback."))

    manager = _resolve_background_manager(app, adapter.cb.background)
    if !result_ready(manager, parsed.cache_key, parsed.job_id)
        throw(MCPError("Task result not ready. Poll tasks/get until status is 'completed'."))
    end

    built = _mcp_build_callback_inputs(cbmap, adapter, Dict{String, Any}())
    response = HTTP.Response(200, ["Content-Type" => "application/json"])
    context = CallbackContext(
        response,
        built.outputs_list,
        built.inputs_list,
        built.state_list,
        String[];
        request = request,
    )
    cb_result = try
        _poll_background_callback(
            app,
            adapter.cb,
            adapter.output_sym,
            built.outputs_list,
            context,
            parsed.cache_key,
            parsed.job_id,
        )
    catch err
        if err isa PreventUpdate
            Dict{Symbol, Any}(:response => Dict{String, Any}(), :multi => true)
        else
            throw(MCPCallbackExecutionError("Background task $(parsed.tool_name) failed: $(sprint(showerror, err))"))
        end
    end

    return _mcp_format_callback_response(cbmap, adapter, _mcp_roundtrip_json(cb_result))
end

function mcp_cancel_task(
    app::DashApp,
    state::MCPAppState,
    cbmap::MCPCallbackMap,
    task_id::AbstractString,
)::Dict{String, Any}
    parsed = _mcp_parse_task_id(state, task_id)
    adapter = get(cbmap.by_tool_name, parsed.tool_name, nothing)
    (isnothing(adapter) || !is_background(adapter.cb)) &&
        throw(MCPError("No background callback manager configured."))

    manager = _resolve_background_manager(app, adapter.cb.background)
    terminate_job!(manager, parsed.job_id)
    _forget_app_job!(app, parsed.job_id)

    res = Dict{String, Any}(
        "taskId" => String(task_id),
        "status" => "cancelled",
        "createdAt" => parsed.created_at,
        "lastUpdatedAt" => _mcp_utc_iso8601(),
    )
    if hasproperty(manager, :expire) && !isnothing(manager.expire)
        res["ttl"] = round(Int, manager.expire * 1000)
    end
    return res
end
