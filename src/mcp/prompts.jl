# MCP prompts/list and prompts/get support.

function mcp_list_prompts(app::DashApp, state::MCPAppState)::Dict{String, Any}
    entries = lock(state.lock) do
        collect(values(state.prompts))
    end
    prompts = Dict{String, Any}[]
    for entry in entries
        d = Dict{String, Any}("name" => entry.name)
        if !isnothing(entry.description)
            d["description"] = entry.description
        end
        if !isempty(entry.arguments)
            d["arguments"] = entry.arguments
        end
        push!(prompts, d)
    end
    return Dict{String, Any}("prompts" => prompts)
end

function _mcp_normalize_prompt_result(entry::MCPPromptEntry, raw)::Dict{String, Any}
    if raw isa AbstractString
        res = Dict{String, Any}(
            "messages" => Any[
                Dict{String, Any}(
                    "role" => "user",
                    "content" => Dict{String, Any}("type" => "text", "text" => String(raw)),
                ),
            ],
        )
        !isnothing(entry.description) && (res["description"] = entry.description)
        return res
    elseif raw isa AbstractVector
        res = Dict{String, Any}("messages" => _mcp_roundtrip_json(raw))
        !isnothing(entry.description) && (res["description"] = entry.description)
        return res
    elseif raw isa AbstractDict
        res = _mcp_roundtrip_json(raw)
        if !haskey(res, "messages")
            throw(MCPError("Prompt `$(entry.name)` dict result must contain a `messages` key."))
        end
        if !haskey(res, "description") && !isnothing(entry.description)
            res["description"] = entry.description
        end
        return res
    else
        return _mcp_normalize_prompt_result(entry, string(raw))
    end
end

function mcp_get_prompt(
    app::DashApp,
    state::MCPAppState,
    name::AbstractString,
    arguments::AbstractDict,
)::Dict{String, Any}
    pname = String(name)
    entry = lock(state.lock) do
        get(state.prompts, pname, nothing)
    end
    isnothing(entry) && throw(MCPInvalidParamsError("Prompt not found: $(pname)"))

    for arg in entry.arguments
        if get(arg, "required", false) === true && !haskey(arguments, arg["name"])
            throw(MCPInvalidParamsError("Missing required prompt argument: $(arg["name"])"))
        end
    end

    raw = _mcp_invoke_function_tool(entry.func, arguments)
    return _mcp_normalize_prompt_result(entry, raw)
end
