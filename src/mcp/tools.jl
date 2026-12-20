# Built-in MCP tools (get_dash_component, background task tools), callback tools, and plain function tools.

const _MCP_TOOL_GET_COMPONENT = "get_dash_component"
const _MCP_TOOL_BG_GET_RESULT = "get_background_task_result"
const _MCP_TOOL_BG_CANCEL = "cancel_background_task"

const _MCP_GET_COMPONENT_INPUT_SCHEMA = Dict{String, Any}(
    "type" => "object",
    "properties" => Dict{String, Any}(
        "component_id" => Dict{String, Any}(
            "type" => "string",
            "description" => "The component ID to query",
        ),
        "property" => Dict{String, Any}(
            "type" => "string",
            "description" => "The property name to read (e.g. 'options', 'value'). Omit to list all defined properties.",
        ),
    ),
    "required" => Any["component_id"],
)

const _MCP_GET_COMPONENT_OUTPUT_SCHEMA = Dict{String, Any}(
    "type" => "object",
    "properties" => Dict{String, Any}(
        "component_id" => Dict{String, Any}("type" => "string"),
        "component_type" => Dict{String, Any}("type" => "string"),
        "label" => Dict{String, Any}("type" => "array", "items" => Dict{String, Any}("type" => "string")),
        "properties" => Dict{String, Any}(
            "type" => "object",
            "additionalProperties" => Dict{String, Any}(
                "type" => "object",
                "properties" => Dict{String, Any}(
                    "initial_value" => Dict{String, Any}(),
                    "modified_by_tool" => Dict{String, Any}("type" => "array", "items" => Dict{String, Any}("type" => "string")),
                    "input_to_tool" => Dict{String, Any}("type" => "array", "items" => Dict{String, Any}("type" => "string")),
                ),
            ),
        ),
    ),
    "required" => Any["component_id", "component_type", "properties"],
)

function _mcp_has_background_callbacks(app::DashApp)::Bool
    return any(is_background, values(app.callbacks))
end

# ---------------------------------------------------------------------------
# Built-in: get_dash_component
# ---------------------------------------------------------------------------

function _mcp_get_component_tool_spec()::Dict{String, Any}
    return Dict{String, Any}(
        "name" => _MCP_TOOL_GET_COMPONENT,
        "description" => "Get a component's properties, values, and tool relationships. If property is omitted, returns all defined properties. If property is specified, returns only that property. See the dash://components resource for available component IDs.",
        "inputSchema" => _MCP_GET_COMPONENT_INPUT_SCHEMA,
        "outputSchema" => _MCP_GET_COMPONENT_OUTPUT_SCHEMA,
    )
end

function _mcp_call_get_dash_component(cbmap::MCPCallbackMap, arguments::AbstractDict)::Dict{String, Any}
    comp_id = string(get(arguments, "component_id", ""))
    if isempty(comp_id)
        return Dict{String, Any}(
            "content" => Any[Dict{String, Any}("type" => "text", "text" => "component_id is required")],
            "isError" => true,
        )
    end

    prop_filter = string(get(arguments, "property", ""))
    comp = _mcp_find_component(cbmap.layout, comp_id)

    if isnothing(comp)
        rendering_tools = String[
            adapter.tool_name
            for adapter in cbmap.adapters
            if any(o -> dep_id_string(o) == comp_id, adapter.cb.dependencies.output)
        ]
        msg = "Component '$(comp_id)' not found in static layout."
        if !isempty(rendering_tools)
            msg *= " However, the following tools would modify it: $(rendering_tools)."
        end
        msg *= " Use the dash://components resource to see statically available component IDs."
        return Dict{String, Any}(
            "content" => Any[Dict{String, Any}("type" => "text", "text" => msg)],
            "isError" => true,
        )
    end

    props = DashBase.get_props(comp)
    candidate_props = Set{String}(String(k) for k in keys(props))
    for k in keys(cbmap.outputs_by_prop)
        prefix = "$(comp_id)."
        if startswith(k, prefix)
            push!(candidate_props, k[(ncodeunits(prefix) + 1):end])
        end
    end
    for k in keys(cbmap.inputs_by_prop)
        prefix = "$(comp_id)."
        if startswith(k, prefix)
            push!(candidate_props, k[(ncodeunits(prefix) + 1):end])
        end
    end

    properties = Dict{String, Any}()
    for prop_name in sort(collect(candidate_props))
        if !isempty(prop_filter) && prop_name != prop_filter
            continue
        end
        id_and_prop = "$(comp_id).$(prop_name)"
        val = _mcp_get_initial_value!(cbmap, id_and_prop)
        if isnothing(val)
            val = get(props, Symbol(prop_name), nothing)
        end
        isnothing(val) && continue

        modified_by = String[a.tool_name for a in get(cbmap.outputs_by_prop, id_and_prop, MCPCallbackAdapter[])]
        input_to = String[a.tool_name for a in get(cbmap.inputs_by_prop, id_and_prop, MCPCallbackAdapter[])]

        properties[prop_name] = Dict{String, Any}(
            "initial_value" => val,
            "modified_by_tool" => modified_by,
            "input_to_tool" => input_to,
        )
    end

    structured = Dict{String, Any}(
        "component_id" => comp_id,
        "component_type" => DashBase.get_type(comp),
        "properties" => properties,
    )
    lbls = get(cbmap.component_label_map, comp_id, String[])
    if !isempty(lbls)
        structured["label"] = lbls
    end

    serialized = _mcp_roundtrip_json(structured)
    return Dict{String, Any}(
        "content" => Any[Dict{String, Any}("type" => "text", "text" => JSON3.write(serialized))],
        "structuredContent" => serialized,
        "isError" => false,
    )
end

# ---------------------------------------------------------------------------
# Built-in: background task tools
# ---------------------------------------------------------------------------

function _mcp_background_task_tool_specs()::Vector{Dict{String, Any}}
    return Dict{String, Any}[
        Dict{String, Any}(
            "name" => _MCP_TOOL_BG_GET_RESULT,
            "description" => "Poll for the result of a long-running background callback. Pass the taskId returned by the original tool call. If the task is still running, call this tool again. If complete, returns the callback result.",
            "inputSchema" => Dict{String, Any}(
                "type" => "object",
                "properties" => Dict{String, Any}(
                    "taskId" => Dict{String, Any}(
                        "type" => "string",
                        "description" => "The taskId returned by the background callback tool.",
                    ),
                ),
                "required" => Any["taskId"],
            ),
        ),
        Dict{String, Any}(
            "name" => _MCP_TOOL_BG_CANCEL,
            "description" => "Cancel a running background callback.",
            "inputSchema" => Dict{String, Any}(
                "type" => "object",
                "properties" => Dict{String, Any}(
                    "taskId" => Dict{String, Any}(
                        "type" => "string",
                        "description" => "The taskId of the background task to cancel.",
                    ),
                ),
                "required" => Any["taskId"],
            ),
        ),
    ]
end

# ---------------------------------------------------------------------------
# Plain function tools registered via mcp_tool!(func, app, ...)
# ---------------------------------------------------------------------------

function _mcp_build_function_input_schema(func::Function)::Dict{String, Any}
    ms = collect(methods(func))
    properties = Dict{String, Any}()
    required = String[]

    if !isempty(ms)
        # Pick the method with the most positional arguments (handles default-arg methods)
        non_va = [m for m in ms if !m.isva]
        chosen = isempty(non_va) ? ms[1] : argmax(m -> m.nargs, non_va)
        min_pos = isempty(non_va) ? 0 : minimum(m -> m.nargs - 1, non_va)

        argnames = Base.method_argnames(chosen)[2:end]
        sig_params = try
            Base.unwrap_unionall(chosen.sig).parameters[2:end]
        catch
            Any[Any for _ in argnames]
        end

        for (i, raw_name) in enumerate(argnames)
            pname = String(raw_name)
            (isempty(pname) || startswith(pname, "#")) && continue
            ptype = i <= length(sig_params) ? sig_params[i] : Any
            schema, nullable = _mcp_type_to_json_schema(ptype)
            properties[pname] = isnothing(schema) ? Dict{String, Any}() : schema
            if i <= min_pos && !nullable
                push!(required, pname)
            end
        end

        for kw in Base.kwarg_decl(chosen)
            kw_str = String(kw)
            endswith(kw_str, "...") && continue
            if !haskey(properties, kw_str)
                properties[kw_str] = Dict{String, Any}()
            end
        end
    end

    result = Dict{String, Any}("type" => "object", "properties" => properties)
    !isempty(required) && (result["required"] = required)
    return result
end

function _mcp_function_tool_spec(state::MCPAppState, entry::MCPFunctionTool)::Dict{String, Any}
    desc = if !isnothing(entry.description)
        entry.description
    else
        expose = isnothing(entry.expose_docstring) ? state.config.expose_callback_docstrings : entry.expose_docstring
        doc = expose ? _mcp_func_docstring(entry.func) : nothing
        isnothing(doc) ? "MCP tool" : doc
    end

    in_schema = isnothing(entry.input_schema) ? _mcp_build_function_input_schema(entry.func) : entry.input_schema
    tool = Dict{String, Any}(
        "name" => entry.name,
        "description" => desc,
        "inputSchema" => in_schema,
    )
    if !isnothing(entry.output_schema)
        tool["outputSchema"] = entry.output_schema
    end
    return tool
end

function _mcp_invoke_function_tool(func::Function, arguments::AbstractDict)
    isempty(arguments) && return func()
    ms = collect(methods(func))
    non_va = [m for m in ms if !m.isva]
    # Try positional matching when all provided keys match positional argument names
    for m in sort(non_va; by = x -> x.nargs, rev = true)
        pos_names = String[String(n) for n in Base.method_argnames(m)[2:end]]
        kw_names = Set(String(k) for k in Base.kwarg_decl(m) if !endswith(String(k), "..."))
        has_var_kw = any(k -> endswith(String(k), "..."), Base.kwarg_decl(m))

        pos_count = count(n -> haskey(arguments, n), pos_names)
        if pos_count == length(pos_names)
            pos_args = Any[arguments[n] for n in pos_names]
            pos_set = Set(pos_names)
            extra_kw = Pair{Symbol, Any}[Symbol(k) => v for (k, v) in arguments if !(k in pos_set)]
            if isempty(extra_kw)
                return func(pos_args...)
            elseif has_var_kw || all(p -> String(p.first) in kw_names, extra_kw)
                return func(pos_args...; extra_kw...)
            end
        end
    end
    # Fallback to pure keyword call
    return func(; (Symbol(k) => v for (k, v) in arguments)...)
end

function _mcp_call_function_tool(entry::MCPFunctionTool, arguments::AbstractDict)::Dict{String, Any}
    try
        result = _mcp_invoke_function_tool(entry.func, arguments)
        serialized = _mcp_roundtrip_json(result)
        return Dict{String, Any}(
            "content" => Any[Dict{String, Any}("type" => "text", "text" => JSON3.write(serialized))],
            "structuredContent" => Dict{String, Any}("result" => serialized),
            "isError" => false,
        )
    catch err
        return Dict{String, Any}(
            "content" => Any[Dict{String, Any}("type" => "text", "text" => "$(typeof(err)): $(sprint(showerror, err))")],
            "isError" => true,
        )
    end
end

# ---------------------------------------------------------------------------
# Unified list_tools & call_tool
# ---------------------------------------------------------------------------

function mcp_list_tools(app::DashApp, state::MCPAppState, cbmap::MCPCallbackMap)::Dict{String, Any}
    tools = Dict{String, Any}[]

    # 1. Callback tools
    for adapter in cbmap.adapters
        _mcp_adapter_is_valid(cbmap, adapter) || continue
        push!(tools, _mcp_adapter_as_tool(cbmap, adapter))
    end

    # 2. Background task tools (only when background callbacks exist)
    if _mcp_has_background_callbacks(app)
        append!(tools, _mcp_background_task_tool_specs())
    end

    # 3. Built-in get_dash_component tool
    if state.config.include_layout
        push!(tools, _mcp_get_component_tool_spec())
    end

    # 4. Registered plain function tools
    func_entries = lock(state.lock) do
        collect(values(state.function_tools))
    end
    for entry in func_entries
        push!(tools, _mcp_function_tool_spec(state, entry))
    end

    return Dict{String, Any}("tools" => tools)
end

function mcp_call_tool(
    app::DashApp,
    state::MCPAppState,
    cbmap::MCPCallbackMap,
    tool_name::AbstractString,
    arguments::AbstractDict,
    request::HTTP.Request;
    task = nothing,
)::Dict{String, Any}
    tname = String(tool_name)

    # 1. Callback tools
    adapter = get(cbmap.by_tool_name, tname, nothing)
    if !isnothing(adapter)
        cb_response = try
            _mcp_run_callback(cbmap, adapter, arguments, request)
        catch err
            if err isa MCPCallbackExecutionError
                return Dict{String, Any}(
                    "content" => Any[Dict{String, Any}("type" => "text", "text" => err.message)],
                    "isError" => true,
                )
            end
            rethrow(err)
        end

        if is_background(adapter.cb)
            task_result = mcp_create_task(state, cb_response, adapter)
            return isnothing(task) ? mcp_task_result_to_tool_result(task_result) : task_result
        end

        return _mcp_format_callback_response(cbmap, adapter, cb_response)
    end

    # 2. Background task tools
    if _mcp_has_background_callbacks(app)
        if tname == _MCP_TOOL_BG_GET_RESULT
            task_id = string(get(arguments, "taskId", ""))
            status = mcp_get_task(app, state, cbmap, task_id)
            if status["status"] == "completed"
                return mcp_get_task_result(app, state, cbmap, task_id, request)
            end
            return Dict{String, Any}(
                "content" => Any[Dict{String, Any}("type" => "text", "text" => JSON3.write(status))],
                "isError" => false,
            )
        elseif tname == _MCP_TOOL_BG_CANCEL
            task_id = string(get(arguments, "taskId", ""))
            res = mcp_cancel_task(app, state, cbmap, task_id)
            return Dict{String, Any}(
                "content" => Any[Dict{String, Any}("type" => "text", "text" => JSON3.write(res))],
                "isError" => false,
            )
        end
    end

    # 3. Built-in get_dash_component
    if tname == _MCP_TOOL_GET_COMPONENT && state.config.include_layout
        return _mcp_call_get_dash_component(cbmap, arguments)
    end

    # 4. Registered plain function tools
    func_entry = lock(state.lock) do
        get(state.function_tools, tname, nothing)
    end
    if !isnothing(func_entry)
        return _mcp_call_function_tool(func_entry, arguments)
    end

    throw(MCPToolNotFoundError("Tool not found: $(tname). The app's callbacks may have changed. Please call tools/list to refresh your tool list."))
end
