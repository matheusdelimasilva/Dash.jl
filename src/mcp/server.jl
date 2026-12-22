# Streamable HTTP transport, session management, JSON-RPC 2.0 dispatcher, and enable_mcp!.

const _MCP_ROUTE_HANDLERS = Dict{String, Function}()
const _MCP_ROUTE_LOCK = ReentrantLock()

function _mcp_current_session_id(state::MCPAppState)::String
    if !isnothing(state.session_provider)
        val = state.session_provider()
        !isnothing(val) && return String(val)
    end
    return _mcp_default_session_id()
end

function _mcp_check_session!(state::MCPAppState, request::HTTP.Request, method::AbstractString)::Bool
    return lock(state.lock) do
        if method == "initialize"
            state.session_id = _mcp_current_session_id(state)
            return false
        end
        client_sid = HTTP.header(request, "Mcp-Session-Id", "")
        if !isempty(client_sid)
            current = _mcp_current_session_id(state)
            if client_sid != state.session_id || current != state.session_id
                state.session_id = current
                empty!(state.callback_maps)
                return true
            end
        end
        return false
    end
end

function _mcp_callback_map_for_request(app::DashApp, state::MCPAppState)::MCPCallbackMap
    cache_by = lock(state.lock) do
        copy(state.config.cache_by)
    end
    cache_key = string(Any[fn() for fn in cache_by])

    return lock(state.lock) do
        maps = state.callback_maps
        if haskey(maps, cache_key)
            cbmap = maps[cache_key]
            # Move to end for LRU eviction
            delete!(maps, cache_key)
            maps[cache_key] = cbmap
            return cbmap
        end
        cbmap = _mcp_build_callback_map(app, state)
        maps[cache_key] = cbmap
        maxsize = state.config.cache_maxsize
        if !isnothing(maxsize) && length(maps) > maxsize
            oldest_key = first(keys(maps))
            delete!(maps, oldest_key)
        end
        return cbmap
    end
end

function _mcp_handle_initialize(app::DashApp, state::MCPAppState)::Dict{String, Any}
    caps = Dict{String, Any}(
        "tools" => Dict{String, Any}("listChanged" => true),
        "resources" => Dict{String, Any}("listChanged" => true),
    )
    has_prompts = lock(state.lock) do
        !isempty(state.prompts)
    end
    if has_prompts
        caps["prompts"] = Dict{String, Any}("listChanged" => true)
    end

    version_str = try
        string(_metadata.dash["version"])
    catch
        "4.5.2"
    end

    return Dict{String, Any}(
        "protocolVersion" => MCP_PROTOCOL_VERSION,
        "capabilities" => caps,
        "serverInfo" => Dict{String, Any}(
            "name" => "Plotly Dash",
            "version" => version_str,
        ),
        "instructions" => "This is a Dash web application. Dash apps are stateless: calling a tool executes a callback and returns its result to you, but does NOT update the user's browser. Use tool results to answer questions about what the app would produce for given inputs.",
    )
end

function _mcp_jsonrpc_response(request_id, result::AbstractDict)::Dict{String, Any}
    return Dict{String, Any}(
        "jsonrpc" => "2.0",
        "id" => request_id,
        "result" => result,
    )
end

function _mcp_jsonrpc_error(request_id, code::Int, message::AbstractString)::Dict{String, Any}
    return Dict{String, Any}(
        "jsonrpc" => "2.0",
        "id" => request_id,
        "error" => Dict{String, Any}(
            "code" => code,
            "message" => String(message),
        ),
    )
end

function _process_mcp_message(
    app::DashApp,
    data::AbstractDict;
    request::HTTP.Request = HTTP.Request("POST", "/"),
)::Union{Nothing, Dict{String, Any}}
    state = _get_or_create_mcp_state!(app)
    method = string(get(data, "method", ""))
    raw_params = get(data, "params", nothing)
    params = raw_params isa AbstractDict ? _mcp_plain_json(raw_params) : Dict{String, Any}()
    has_id = haskey(data, "id") && !isnothing(data["id"])
    raw_id = has_id ? data["id"] : ""
    request_id = (raw_id isa AbstractString || raw_id isa Integer) ? raw_id : ""

    if startswith(method, "notifications/") && !has_id
        return nothing
    end

    cbmap = try
        _mcp_callback_map_for_request(app, state)
    catch err
        return _mcp_jsonrpc_error(request_id, -32603, "cache_by failed: $(sprint(showerror, err))")
    end

    try
        result = if method == "initialize"
            _mcp_handle_initialize(app, state)
        elseif method == "ping"
            Dict{String, Any}()
        elseif method == "tools/list"
            mcp_list_tools(app, state, cbmap)
        elseif method == "tools/call"
            tname = string(get(params, "name", ""))
            raw_args = get(params, "arguments", nothing)
            args = raw_args isa AbstractDict ? _mcp_plain_json(raw_args) : Dict{String, Any}()
            task_arg = get(params, "task", nothing)
            mcp_call_tool(app, state, cbmap, tname, args, request; task = task_arg)
        elseif method == "resources/list"
            mcp_list_resources(app, state)
        elseif method == "resources/templates/list"
            mcp_list_resource_templates(app, state)
        elseif method == "resources/read"
            mcp_read_resource(app, state, string(get(params, "uri", "")))
        elseif method == "tasks/get"
            mcp_get_task(app, state, cbmap, string(get(params, "taskId", "")))
        elseif method == "tasks/result"
            mcp_get_task_result(app, state, cbmap, string(get(params, "taskId", "")), request)
        elseif method == "tasks/cancel"
            mcp_cancel_task(app, state, cbmap, string(get(params, "taskId", "")))
        elseif method == "prompts/list"
            mcp_list_prompts(app, state)
        elseif method == "prompts/get"
            pname = string(get(params, "name", ""))
            raw_args = get(params, "arguments", nothing)
            args = raw_args isa AbstractDict ? _mcp_plain_json(raw_args) : Dict{String, Any}()
            mcp_get_prompt(app, state, pname, args)
        elseif startswith(method, "notifications/")
            return nothing
        else
            throw(MCPToolNotFoundError("Unknown method: $(method)"))
        end

        return _mcp_jsonrpc_response(request_id, result)
    catch err
        if err isa AbstractMCPError
            return _mcp_jsonrpc_error(request_id, err.code, err.message)
        end
        return _mcp_jsonrpc_error(request_id, -32603, "$(typeof(err)): $(sprint(showerror, err))")
    end
end

function _mcp_json_http_response(state::MCPAppState, status::Int, body_obj)::HTTP.Response
    headers = Pair{String, String}["Content-Type" => "application/json"]
    sid = lock(() -> state.session_id, state.lock)
    if !isempty(sid)
        push!(headers, "Mcp-Session-Id" => sid)
    end
    return HTTP.Response(status, headers, body = JSON3.write(body_obj))
end

const _MCP_LOCAL_ORIGINS = String["$(scheme)://$(host):*"
    for scheme in ("http", "https") for host in ("localhost", "127.0.0.1", "[::1]")]

"""
Whether a request may use the endpoint, judged by its `Origin` header. The MCP transport spec
requires this check against DNS rebinding, where a web page reaches a local server under its own
host name. `Origin` then matches `Host`, so comparing the two would not help: anything but
localhost has to be listed in `allowed_origins`.
"""
function _mcp_origin_allowed(state::MCPAppState, request::HTTP.Request)::Bool
    HTTP.hasheader(request, "Origin") || return true
    origin = lowercase(HTTP.header(request, "Origin"))
    allowed = lock(() -> copy(state.config.allowed_origins), state.lock)
    return any(p -> _origin_matches_pattern(origin, lowercase(p)), Iterators.flatten((_MCP_LOCAL_ORIGINS, allowed)))
end

function _handle_mcp_http(request::HTTP.Request, app::DashApp, route_path::String)::HTTP.Response
    state = _get_mcp_state(app)
    if isnothing(state) || !state.enabled || state.path != route_path
        return HTTP.Response(404, ["Content-Type" => "application/json"], body = JSON3.write(Dict("error" => "Not found")))
    end

    if !_mcp_origin_allowed(state, request)
        return HTTP.Response(
            403,
            ["Content-Type" => "application/json"],
            body = JSON3.write(Dict("error" => "Origin not allowed")),
        )
    end

    method = uppercase(String(request.method))

    if method == "GET"
        sid = lock(() -> state.session_id, state.lock)
        headers = Pair{String, String}[
            "Content-Type" => "text/event-stream",
            "Cache-Control" => "no-cache, no-transform",
        ]
        !isempty(sid) && push!(headers, "Mcp-Session-Id" => sid)
        return HTTP.Response(200, headers, body = ": mcp stream open\n\n")
    elseif method == "DELETE"
        return HTTP.Response(
            405,
            ["Content-Type" => "application/json"],
            body = JSON3.write(Dict("error" => "Method not allowed")),
        )
    elseif method != "POST"
        return HTTP.Response(
            405,
            ["Content-Type" => "application/json"],
            body = JSON3.write(Dict("error" => "Method not allowed")),
        )
    end

    content_type = HTTP.header(request, "Content-Type", "")
    if !occursin("application/json", lowercase(content_type))
        return HTTP.Response(
            415,
            ["Content-Type" => "application/json"],
            body = JSON3.write(Dict("error" => "Content-Type must be application/json")),
        )
    end

    raw_body = String(copy(request.body))
    data = try
        parsed = JSON3.read(raw_body)
        parsed isa JSON3.Object ? _mcp_plain_json(parsed) : nothing
    catch
        nothing
    end
    if isnothing(data)
        return HTTP.Response(
            400,
            ["Content-Type" => "application/json"],
            body = JSON3.write(Dict("error" => "Invalid JSON")),
        )
    end

    rpc_method = string(get(data, "method", ""))
    is_stale = _mcp_check_session!(state, request, rpc_method)
    response_data = _process_mcp_message(app, data; request = request)

    if isnothing(response_data)
        return HTTP.Response(202, Pair{String, String}[], body = "")
    end

    if is_stale
        payload = Any[
            Dict{String, Any}("jsonrpc" => "2.0", "method" => "notifications/tools/list_changed"),
            Dict{String, Any}("jsonrpc" => "2.0", "method" => "notifications/resources/list_changed"),
            response_data,
        ]
        return _mcp_json_http_response(state, 200, payload)
    end

    return _mcp_json_http_response(state, 200, response_data)
end

function _ensure_mcp_route!(normalized_path::String)
    lock(_MCP_ROUTE_LOCK) do
        handler = get(_MCP_ROUTE_HANDLERS, normalized_path, nothing)
        already_hooked = !isnothing(handler) && any(h -> h.func === handler, Hooks.get_hooks(:routes))
        if !already_hooked
            handler = (request::HTTP.Request, app::DashApp) -> _handle_mcp_http(request, app, normalized_path)
            _MCP_ROUTE_HANDLERS[normalized_path] = handler
            Hooks.route(handler; name = normalized_path, methods = ["POST", "GET", "DELETE"], prefix = true)
        end
    end
    return nothing
end

"""
    enable_mcp!(app::DashApp;
        path = nothing,
        include_layout = nothing,
        include_callbacks = nothing,
        include_clientside_callbacks = nothing,
        include_pages = nothing,
        expose_callback_docstrings = nothing,
        cache_by = nothing,
        cache_maxsize = _MCP_UNSET,
        allowed_origins = nothing)

Enable the Model Context Protocol (MCP) Streamable HTTP endpoint on `app`.

Mounts `POST`, `GET`, and `DELETE` under `app.config.routes_pathname_prefix * path`
(default `path = "_mcp"`, or `ENV["DASH_MCP_PATH"]` when `path === nothing`) via
`Dash.Hooks.route`. Any optional configuration keywords are forwarded to
[`configure_mcp!`](@ref).
"""
function enable_mcp!(
    app::DashApp;
    path::Union{Nothing, AbstractString} = nothing,
    include_layout::Union{Nothing, Bool} = nothing,
    include_callbacks::Union{Nothing, Bool} = nothing,
    include_clientside_callbacks::Union{Nothing, Bool} = nothing,
    include_pages::Union{Nothing, Bool} = nothing,
    expose_callback_docstrings::Union{Nothing, Bool} = nothing,
    cache_by = nothing,
    cache_maxsize = _MCP_UNSET,
    allowed_origins::Union{Nothing, AbstractVector{<:AbstractString}} = nothing,
)
    normalized_path = _mcp_normalize_path(path)
    state = _get_or_create_mcp_state!(app)
    lock(state.lock) do
        state.enabled = true
        state.path = normalized_path
        state.session_id = _mcp_current_session_id(state)
        empty!(state.callback_maps)
    end

    if !isnothing(include_layout) ||
       !isnothing(include_callbacks) ||
       !isnothing(include_clientside_callbacks) ||
       !isnothing(include_pages) ||
       !isnothing(expose_callback_docstrings) ||
       !isnothing(cache_by) ||
       !(cache_maxsize isa _MCPUnset) ||
       !isnothing(allowed_origins)
        configure_mcp!(
            app;
            include_layout = include_layout,
            include_callbacks = include_callbacks,
            include_clientside_callbacks = include_clientside_callbacks,
            include_pages = include_pages,
            expose_callback_docstrings = expose_callback_docstrings,
            cache_by = cache_by,
            cache_maxsize = cache_maxsize,
            allowed_origins = allowed_origins,
        )
    end

    _ensure_mcp_route!(normalized_path)
    return app
end
