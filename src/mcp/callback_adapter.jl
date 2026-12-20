# Callback adapter, PropRoles, JSON Schema inference, callback execution, and result formatting.

# ---------------------------------------------------------------------------
# Semantic PropRoles (mirrors dash/mcp/primitives/tools/prop_roles.py)
# ---------------------------------------------------------------------------

struct _MCPPropRole
    identifiers::Vector{Tuple{Union{Nothing, String}, String}}
    description::Union{Nothing, String}
    input_schema::Any
end

function _mcp_role_matches(role::_MCPPropRole, comp_type::Union{Nothing, String}, prop::AbstractString)::Bool
    for (ct, p) in role.identifiers
        if p == prop && (isnothing(ct) || ct == comp_type)
            return true
        end
    end
    return false
end

function _mcp_dropdown_value_schema(param)
    scalar = Dict{String, Any}(
        "anyOf" => Any[
            Dict{String, Any}("type" => "string"),
            Dict{String, Any}("type" => "number"),
            Dict{String, Any}("type" => "boolean"),
        ]
    )
    comp = get(param, :component, nothing)
    if comp isa Component
        props = DashBase.get_props(comp)
        if get(props, :multi, false) === true
            return Dict{String, Any}("type" => "array", "items" => scalar)
        end
    end
    return scalar
end

const _MCP_ROLE_TABULAR = _MCPPropRole(
    [("DataTable", "data"), ("AgGrid", "rowData")],
    "Returns tabular data",
    nothing,
)

const _MCP_PROP_ROLES = _MCPPropRole[
    _MCP_ROLE_TABULAR,
    _MCPPropRole(
        [
            ("DatePickerSingle", "date"),
            ("DatePickerRange", "start_date"),
            ("DatePickerRange", "end_date"),
        ],
        nothing,
        Dict{String, Any}(
            "type" => "string",
            "format" => "date",
            "pattern" => raw"^\d{4}-\d{2}-\d{2}$",
        ),
    ),
    _MCPPropRole(
        [("Dropdown", "value")],
        nothing,
        _mcp_dropdown_value_schema,
    ),
    _MCPPropRole([("Store", "data")], "Returns data to be remembered client-side", nothing),
    _MCPPropRole([("Download", "data")], "Returns downloadable content", nothing),
    _MCPPropRole([("Markdown", "children")], "Returns formatted text", nothing),
    _MCPPropRole(
        [(nothing, "figure")],
        "Returns chart/visualization data",
        Dict{String, Any}(
            "type" => "object",
            "properties" => Dict{String, Any}(
                "data" => Dict{String, Any}("type" => "array", "items" => Dict{String, Any}("type" => "object")),
                "layout" => Dict{String, Any}("type" => "object"),
                "frames" => Dict{String, Any}("type" => "array", "items" => Dict{String, Any}("type" => "object")),
            ),
        ),
    ),
    _MCPPropRole([(nothing, "children")], "Returns content", nothing),
    _MCPPropRole([(nothing, "value")], "Returns the current value", nothing),
    _MCPPropRole([(nothing, "options")], "Returns available options", nothing),
    _MCPPropRole([(nothing, "columns")], "Returns column definitions", nothing),
    _MCPPropRole([(nothing, "style")], "Updates styling", nothing),
    _MCPPropRole([(nothing, "disabled")], "Updates enabled/disabled state", nothing),
]

function _mcp_describe_output_prop(comp_type::Union{Nothing, String}, prop::AbstractString)::Union{Nothing, String}
    for role in _MCP_PROP_ROLES
        if !isnothing(role.description) && _mcp_role_matches(role, comp_type, prop)
            return role.description
        end
    end
    return nothing
end

function _mcp_override_input_schema(param)::Union{Nothing, Dict{String, Any}}
    comp_type = get(param, :component_type, nothing)
    prop = get(param, :property, "")
    for role in _MCP_PROP_ROLES
        isnothing(role.input_schema) && continue
        _mcp_role_matches(role, comp_type, prop) || continue
        if role.input_schema isa Function
            return role.input_schema(param)
        end
        return deepcopy(role.input_schema)
    end
    return nothing
end

# ---------------------------------------------------------------------------
# Name sanitization & Julia signature / type introspection
# ---------------------------------------------------------------------------

function _mcp_sanitize_name(name::AbstractString)::String
    max_len = 64
    sanitized = replace(String(name), r"[^a-zA-Z0-9_]" => "_")
    sanitized = strip(replace(sanitized, r"_+" => "_"), '_')
    if !isempty(sanitized) && isdigit(first(sanitized))
        sanitized = "cb_" * sanitized
    end
    full = isempty(sanitized) ? "unnamed_callback" : String(sanitized)
    if length(full) <= max_len
        return full
    end
    hash_suffix = bytes2hex(SHA.sha256(full))[1:8]
    truncated = rstrip(full[1:(max_len - 9)], '_')
    return "$(truncated)_$(hash_suffix)"
end

function _mcp_type_to_json_schema(@nospecialize(T))
    (isnothing(T) || T === Any) && return (nothing, false)
    if T isa Union
        parts = Base.uniontypes(T)
        nullable = any(p -> p === Nothing || p === Missing, parts)
        non_null = [p for p in parts if p !== Nothing && p !== Missing]
        if length(non_null) == 1
            sub, _ = _mcp_type_to_json_schema(non_null[1])
            return (sub, nullable)
        elseif !isempty(non_null)
            schemas = Any[]
            for p in non_null
                s, _ = _mcp_type_to_json_schema(p)
                !isnothing(s) && push!(schemas, s)
            end
            isempty(schemas) && return (nothing, nullable)
            return (Dict{String, Any}("anyOf" => schemas), nullable)
        end
        return (nothing, nullable)
    end
    if T === Bool
        return (Dict{String, Any}("type" => "boolean"), false)
    elseif T <: Integer
        return (Dict{String, Any}("type" => "integer"), false)
    elseif T <: Real
        return (Dict{String, Any}("type" => "number"), false)
    elseif T <: AbstractString
        return (Dict{String, Any}("type" => "string"), false)
    elseif T <: AbstractVector
        el = eltype(T)
        if el === Any
            return (Dict{String, Any}("type" => "array"), false)
        end
        item_schema, _ = _mcp_type_to_json_schema(el)
        if isnothing(item_schema)
            return (Dict{String, Any}("type" => "array"), false)
        end
        return (Dict{String, Any}("type" => "array", "items" => item_schema), false)
    elseif T <: AbstractDict
        return (Dict{String, Any}("type" => "object"), false)
    end
    return (nothing, false)
end

function _mcp_value_to_json_schema(val)::Union{Nothing, Dict{String, Any}}
    isnothing(val) && return nothing
    if val isa Bool
        return Dict{String, Any}("type" => "boolean")
    elseif val isa Integer
        return Dict{String, Any}("type" => "integer")
    elseif val isa Real
        return Dict{String, Any}("type" => "number")
    elseif val isa AbstractString
        return Dict{String, Any}("type" => "string")
    elseif val isa AbstractVector || val isa Tuple
        return Dict{String, Any}("type" => "array")
    elseif val isa AbstractDict || val isa NamedTuple
        return Dict{String, Any}("type" => "object")
    end
    return nothing
end

function _mcp_select_method(func::Function, expected_args::Int)
    ms = collect(methods(func))
    isempty(ms) && return nothing
    exact = [m for m in ms if !m.isva && (m.nargs - 1) == expected_args]
    if length(exact) == 1
        return exact[1]
    end
    if length(ms) == 1 && !ms[1].isva
        return ms[1]
    end
    return isempty(exact) ? nothing : exact[1]
end

function _mcp_extract_func_params(func::Function, n_deps::Int; skip_first::Bool = false)
    expected = n_deps + (skip_first ? 1 : 0)
    m = _mcp_select_method(func, expected)
    names = String[]
    types = Any[]
    if !isnothing(m)
        argnames = Base.method_argnames(m)[2:end]
        sig_params = try
            Base.unwrap_unionall(m.sig).parameters[2:end]
        catch
            Any[Any for _ in argnames]
        end
        start_idx = skip_first ? 2 : 1
        for i in start_idx:length(argnames)
            raw = String(argnames[i])
            clean = (isempty(raw) || raw == "#unused#" || startswith(raw, "#") || raw == "_") ?
                "param_$(length(names))" : raw
            push!(names, clean)
            push!(types, i <= length(sig_params) ? sig_params[i] : Any)
        end
    end
    while length(names) < n_deps
        push!(names, "param_$(length(names))")
        push!(types, Any)
    end
    return (names[1:n_deps], types[1:n_deps])
end

function _mcp_func_docstring(func::Function)::Union{Nothing, String}
    try
        d = Base.Docs.doc(func)
        s = strip(string(d))
        if isempty(s) || startswith(s, "No documentation found.")
            return nothing
        end
        return s
    catch
        return nothing
    end
end

# ---------------------------------------------------------------------------
# CallbackAdapter & CallbackMap
# ---------------------------------------------------------------------------

const _MCP_EXCLUDED_PROPS = Set([:id, :className, :style])
const _MCP_MAX_VALUE_LEN = 200

const _MCP_CALLBACK_OUTPUT_SCHEMA = Dict{String, Any}(
    "type" => "object",
    "properties" => Dict{String, Any}(
        "multi" => Dict{String, Any}("type" => "boolean"),
        "response" => Dict{String, Any}(
            "type" => "object",
            "additionalProperties" => Dict{String, Any}("type" => "object"),
        ),
        "sideUpdate" => Dict{String, Any}(
            "type" => "object",
            "additionalProperties" => Dict{String, Any}("type" => "object"),
        ),
    ),
)

mutable struct MCPCallbackAdapter
    app::DashApp
    output_id::String
    output_sym::Symbol
    cb::Callback
    tool_name::String
    setting::Union{Nothing, MCPCallbackSetting}
    param_names::Vector{String}
    param_types::Vector{Any}
    initial_output_computed::Bool
    initial_output::Dict{String, Any}
end

mutable struct MCPCallbackMap
    app::DashApp
    state::MCPAppState
    layout::Any
    adapters::Vector{MCPCallbackAdapter}
    by_tool_name::Dict{String, MCPCallbackAdapter}
    outputs_by_prop::Dict{String, Vector{MCPCallbackAdapter}}
    inputs_by_prop::Dict{String, Vector{MCPCallbackAdapter}}
    component_label_map::Dict{String, Vector{String}}
end

function _mcp_build_callback_map(app::DashApp, state::MCPAppState)::MCPCallbackMap
    layout = _mcp_resolved_layout(app)
    include_by_default = state.config.include_callbacks

    # Collect eligible server-side callbacks in deterministic order
    raw = Tuple{Symbol, String, Callback, Union{Nothing, MCPCallbackSetting}}[]
    for cb_sym in sort(collect(keys(app.callbacks)); by = string)
        cb = app.callbacks[cb_sym]
        cb.func isa Function || continue
        setting = get(state.callback_settings, cb_sym, nothing)
        enabled = if !isnothing(setting) && !isnothing(setting.enabled)
            setting.enabled
        else
            include_by_default
        end
        enabled || continue
        push!(raw, (cb_sym, String(cb_sym), cb, setting))
    end

    # Count non-anonymous function names to mirror Python's unique-name rule
    fn_counts = Dict{String, Int}()
    for (_, _, cb, setting) in raw
        if !isnothing(setting) && !isnothing(setting.name)
            continue
        end
        fn_str = String(nameof(cb.func))
        if !isempty(fn_str) && !startswith(fn_str, "#")
            fn_counts[fn_str] = get(fn_counts, fn_str, 0) + 1
        end
    end

    adapters = MCPCallbackAdapter[]
    by_tool_name = Dict{String, MCPCallbackAdapter}()
    used_names = Set{String}()

    for (cb_sym, out_id, cb, setting) in raw
        raw_tool_name = if !isnothing(setting) && !isnothing(setting.name)
            setting.name
        else
            fn_str = String(nameof(cb.func))
            if !isempty(fn_str) && !startswith(fn_str, "#") && get(fn_counts, fn_str, 0) == 1
                fn_str
            else
                out_id
            end
        end
        tool_name = _mcp_sanitize_name(raw_tool_name)
        if tool_name in used_names
            alt = _mcp_sanitize_name(out_id)
            if alt in used_names
                idx = 2
                while "$(tool_name)_$(idx)" in used_names
                    idx += 1
                end
                tool_name = "$(tool_name)_$(idx)"
            else
                tool_name = alt
            end
        end
        push!(used_names, tool_name)

        n_deps = length(cb.dependencies.input) + length(cb.dependencies.state)
        has_progress = !isnothing(cb.background) && !isnothing(cb.background.progress)
        pnames, ptypes = _mcp_extract_func_params(cb.func, n_deps; skip_first = has_progress)

        adapter = MCPCallbackAdapter(
            app, out_id, cb_sym, cb, tool_name, setting, pnames, ptypes, false, Dict{String, Any}()
        )
        push!(adapters, adapter)
        by_tool_name[tool_name] = adapter
    end

    outputs_by_prop = Dict{String, Vector{MCPCallbackAdapter}}()
    inputs_by_prop = Dict{String, Vector{MCPCallbackAdapter}}()
    for adapter in adapters
        for o in adapter.cb.dependencies.output
            key = "$(dep_id_string(o)).$(clean_property_name(o.property))"
            push!(get!(outputs_by_prop, key, MCPCallbackAdapter[]), adapter)
        end
        for dep in vcat(adapter.cb.dependencies.input, adapter.cb.dependencies.state)
            key = "$(dep_id_string(dep)).$(dep.property)"
            push!(get!(inputs_by_prop, key, MCPCallbackAdapter[]), adapter)
        end
    end

    label_map = _mcp_component_label_map(layout)
    return MCPCallbackMap(app, state, layout, adapters, by_tool_name, outputs_by_prop, inputs_by_prop, label_map)
end

function _mcp_find_by_output(cbmap::MCPCallbackMap, id_and_prop::AbstractString)::Union{Nothing, MCPCallbackAdapter}
    cands = get(cbmap.outputs_by_prop, String(id_and_prop), nothing)
    return (isnothing(cands) || isempty(cands)) ? nothing : cands[1]
end

function _mcp_adapter_is_valid(cbmap::MCPCallbackMap, adapter::MCPCallbackAdapter)::Bool
    for dep in vcat(adapter.cb.dependencies.input, adapter.cb.dependencies.state)
        id_str = dep_id_string(dep)
        startswith(id_str, "{") && continue
        isnothing(_mcp_find_component(cbmap.layout, id_str)) && return false
    end
    return true
end

function _mcp_adapter_outputs(cbmap::MCPCallbackMap, adapter::MCPCallbackAdapter)
    result = Vector{Dict{String, Any}}()
    for o in adapter.cb.dependencies.output
        cid = dep_id_string(o)
        prop = clean_property_name(o.property)
        comp = _mcp_find_component(cbmap.layout, cid)
        push!(result, Dict{String, Any}(
            "id_and_prop" => "$(cid).$(prop)",
            "component_id" => cid,
            "property" => prop,
            "component_type" => isnothing(comp) ? nothing : DashBase.get_type(comp),
            "tool_name" => adapter.tool_name,
        ))
    end
    return result
end

function _mcp_get_component_prop(layout, comp_id::AbstractString, prop::AbstractString)
    comp = _mcp_find_component(layout, comp_id)
    isnothing(comp) && return nothing
    props = DashBase.get_props(comp)
    return get(props, Symbol(prop), nothing)
end

function _mcp_initial_output!(cbmap::MCPCallbackMap, adapter::MCPCallbackAdapter, visiting::Set{Symbol})
    adapter.initial_output_computed && return adapter.initial_output
    if adapter.cb.prevent_initial_call || is_background(adapter.cb) || (adapter.output_sym in visiting)
        adapter.initial_output_computed = true
        return adapter.initial_output
    end
    push!(visiting, adapter.output_sym)
    try
        all_deps = vcat(adapter.cb.dependencies.input, adapter.cb.dependencies.state)
        kwargs = Dict{String, Any}()
        for (dep, pname) in zip(all_deps, adapter.param_names)
            cid = dep_id_string(dep)
            id_and_prop = "$(cid).$(dep.property)"
            upstream = _mcp_find_by_output(cbmap, id_and_prop)
            if upstream === adapter || isnothing(upstream)
                kwargs[pname] = _mcp_get_component_prop(cbmap.layout, cid, dep.property)
            else
                kwargs[pname] = _mcp_get_initial_value!(cbmap, id_and_prop, visiting)
            end
        end
        res = _mcp_run_callback(cbmap, adapter, kwargs, HTTP.Request("POST", "/"))
        resp = get(res, "response", nothing)
        if resp isa AbstractDict
            adapter.initial_output = _mcp_plain_json(resp)
        end
    catch
        adapter.initial_output = Dict{String, Any}()
    finally
        delete!(visiting, adapter.output_sym)
        adapter.initial_output_computed = true
    end
    return adapter.initial_output
end

function _mcp_get_initial_value!(cbmap::MCPCallbackMap, id_and_prop::AbstractString, visiting::Set{Symbol} = Set{Symbol}())
    upstream = _mcp_find_by_output(cbmap, id_and_prop)
    if !isnothing(upstream) && !upstream.cb.prevent_initial_call && !is_background(upstream.cb)
        out_map = _mcp_initial_output!(cbmap, upstream, visiting)
        parts = rsplit(id_and_prop, "."; limit = 2)
        if length(parts) == 2
            comp_map = get(out_map, String(parts[1]), nothing)
            if comp_map isa AbstractDict && haskey(comp_map, String(parts[2]))
                return comp_map[String(parts[2])]
            end
        end
    end
    parts = rsplit(id_and_prop, "."; limit = 2)
    length(parts) == 2 || return nothing
    return _mcp_get_component_prop(cbmap.layout, String(parts[1]), String(parts[2]))
end

# ---------------------------------------------------------------------------
# Input schema & description generation
# ---------------------------------------------------------------------------

function _mcp_truncate_value(val, comp_id::AbstractString, prop_name::AbstractString)::String
    text = repr(val)
    if length(text) > _MCP_MAX_VALUE_LEN
        hint = "Use get_dash_component('$(comp_id)', '$(prop_name)') for the full value"
        return "$(first(text, _MCP_MAX_VALUE_LEN))... ($(hint))"
    end
    return text
end

function _mcp_build_input_description(cbmap::MCPCallbackMap, param)::String
    lines = String[]
    comp_id = param[:component_id]
    comp = param[:component]

    # 1. HTML label description
    lbls = get(cbmap.component_label_map, comp_id, String[])
    if !isempty(lbls)
        push!(lines, "Labeled with: $(join(lbls, "; "))")
    end

    # 2. Pattern matching description
    pattern = _mcp_parse_wildcard_id(comp_id)
    if !isnothing(pattern)
        wtype = _mcp_get_wildcard_type(pattern)
        if wtype == "MATCH"
            push!(lines, "Pattern-matching (MATCH) input for $(comp_id). Pass a {id, property, value} object.")
        else
            push!(lines, "Pattern-matching ($(wtype)) input for $(comp_id). Pass a list of {id, property, value} objects.")
        end
    end

    # 3. Component properties description
    if comp isa Component
        props = DashBase.get_props(comp)
        prop_lines = String[]
        for prop_sym in sort(collect(keys(props)); by = string)
            prop_sym in _MCP_EXCLUDED_PROPS && continue
            prop_name = String(prop_sym)
            id_and_prop = "$(comp_id).$(prop_name)"
            upstream = _mcp_find_by_output(cbmap, id_and_prop)
            val = if !isnothing(upstream) && !upstream.cb.prevent_initial_call && !is_background(upstream.cb)
                _mcp_get_initial_value!(cbmap, id_and_prop)
            else
                get(props, prop_sym, nothing)
            end
            tool_name = isnothing(upstream) ? nothing : upstream.tool_name
            (isnothing(val) && isnothing(tool_name)) && continue

            line = if !isnothing(val)
                formatted = _mcp_truncate_value(val, comp_id, prop_name)
                if param[:component_type] == "Store" && prop_name == "storage_type"
                    "storage_type: $(formatted). Describes how to store the value client-side ('memory', 'session', or 'local')."
                else
                    "$(prop_name): $(formatted)"
                end
            else
                prop_name
            end
            if !isnothing(tool_name)
                line *= " (can be updated by tool: `$(tool_name)`)"
            end
            push!(prop_lines, line)
        end
        if !isempty(prop_lines)
            push!(lines, "Component properties for $(comp_id):")
            append!(lines, prop_lines)
        end
    end

    return join(lines, "\n")
end

function _mcp_build_param_schema(cbmap::MCPCallbackMap, param)::Dict{String, Any}
    schema = Dict{String, Any}()

    # 1. Pattern matching schema
    pattern = _mcp_parse_wildcard_id(param[:component_id])
    if !isnothing(pattern)
        wtype = _mcp_get_wildcard_type(pattern)
        matches = _mcp_find_matching_components(cbmap.layout, pattern)
        val_schema = Dict{String, Any}()
        if !isempty(matches)
            m0 = matches[1]
            m0_props = DashBase.get_props(m0)
            m0_val = get(m0_props, Symbol(param[:property]), nothing)
            sub = _mcp_override_input_schema((
                component = m0,
                component_id = something(_mcp_comp_id_str(get(m0_props, :id, nothing)), ""),
                component_type = DashBase.get_type(m0),
                property = param[:property],
            ))
            if isnothing(sub)
                sub = _mcp_value_to_json_schema(m0_val)
            end
            !isnothing(sub) && (val_schema = sub)
        end
        item_schema = Dict{String, Any}(
            "type" => "object",
            "properties" => Dict{String, Any}(
                "id" => Dict{String, Any}("type" => "object"),
                "property" => Dict{String, Any}("type" => "string"),
                "value" => val_schema,
            ),
            "required" => Any["id", "property", "value"],
        )
        schema = wtype == "MATCH" ? item_schema : Dict{String, Any}("type" => "array", "items" => item_schema)
    else
        # 2. Julia method type annotation
        ann_schema, _ = _mcp_type_to_json_schema(param[:annotation])
        if !isnothing(ann_schema)
            schema = ann_schema
        else
            # 3. PropRole override
            ovr = _mcp_override_input_schema(param)
            if !isnothing(ovr)
                schema = ovr
            else
                # 4. Infer from initial value if present
                inferred = _mcp_value_to_json_schema(param[:initial_value])
                !isnothing(inferred) && (schema = inferred)
            end
        end
    end

    desc = _mcp_build_input_description(cbmap, param)
    if !isempty(desc)
        schema["description"] = desc
    end
    return schema
end

function _mcp_build_tool_description(cbmap::MCPCallbackMap, adapter::MCPCallbackAdapter)::String
    if !isnothing(adapter.setting) && !isnothing(adapter.setting.description)
        return adapter.setting.description
    end

    lines = String[]
    outs = _mcp_adapter_outputs(cbmap, adapter)
    if isempty(outs)
        push!(lines, "Dash callback")
    elseif length(outs) == 1
        o = outs[1]
        desc = _mcp_describe_output_prop(o["component_type"], o["property"])
        push!(lines, isnothing(desc) ? "$(o["component_id"]).$(o["property"])" : "$(o["component_id"]).$(o["property"]): $(desc)")
    else
        push!(lines, "Returns $(length(outs)) outputs:")
        for o in outs
            desc = _mcp_describe_output_prop(o["component_type"], o["property"])
            push!(lines, isnothing(desc) ? "- $(o["component_id"]).$(o["property"])" : "- $(o["component_id"]).$(o["property"]): $(desc)")
        end
    end

    expose_doc = if !isnothing(adapter.setting) && !isnothing(adapter.setting.expose_docstring)
        adapter.setting.expose_docstring
    else
        cbmap.state.config.expose_callback_docstrings
    end
    if expose_doc
        doc = _mcp_func_docstring(adapter.cb.func)
        if !isnothing(doc)
            push!(lines, "")
            push!(lines, doc)
        end
    end

    if is_background(adapter.cb)
        push!(lines, "")
        push!(lines, "This is a long-running background operation. It returns a taskId immediately. Call tool `get_background_task_result` with the taskId to poll for the result.")
    end

    return join(lines, "\n")
end

function _mcp_adapter_as_tool(cbmap::MCPCallbackMap, adapter::MCPCallbackAdapter)::Dict{String, Any}
    all_deps = vcat(adapter.cb.dependencies.input, adapter.cb.dependencies.state)
    properties = Dict{String, Any}()
    required = String[]

    for (dep, pname, ptype) in zip(all_deps, adapter.param_names, adapter.param_types)
        cid = dep_id_string(dep)
        prop = dep.property
        id_and_prop = "$(cid).$(prop)"
        comp = _mcp_find_component(cbmap.layout, cid)
        initial_val = _mcp_get_initial_value!(cbmap, id_and_prop)

        _, nullable = _mcp_type_to_json_schema(ptype)
        is_req = if ptype !== Any
            !nullable
        else
            !isnothing(initial_val)
        end

        param = Dict{Symbol, Any}(
            :name => pname,
            :id_and_prop => id_and_prop,
            :component_id => cid,
            :property => prop,
            :annotation => ptype,
            :component_type => isnothing(comp) ? nothing : DashBase.get_type(comp),
            :component => comp,
            :required => is_req,
            :initial_value => initial_val,
        )
        properties[pname] = _mcp_build_param_schema(cbmap, param)
        is_req && push!(required, pname)
    end

    input_schema = Dict{String, Any}(
        "type" => "object",
        "properties" => properties,
    )
    if !isempty(required)
        input_schema["required"] = required
    end

    return Dict{String, Any}(
        "name" => adapter.tool_name,
        "description" => _mcp_build_tool_description(cbmap, adapter),
        "inputSchema" => input_schema,
        "outputSchema" => _MCP_CALLBACK_OUTPUT_SCHEMA,
    )
end

# ---------------------------------------------------------------------------
# Callback execution (regular & background)
# ---------------------------------------------------------------------------

function _mcp_to_named_id(id)
    if id isa AbstractDict
        return (; (Symbol(k) => v for (k, v) in id)...)
    elseif id isa NamedTuple
        return id
    else
        return String(id)
    end
end

function _mcp_expand_dep(dep::Dependency, value)
    id_str = dep_id_string(dep)
    pattern = _mcp_parse_wildcard_id(id_str)
    if isnothing(pattern)
        return (id = dep.id, property = dep.property, value = value)
    end
    if value isa AbstractVector
        return Any[
            (
                id = _mcp_to_named_id(get(item, "id", get(item, :id, dep.id))),
                property = String(get(item, "property", get(item, :property, dep.property))),
                value = get(item, "value", get(item, :value, nothing)),
            )
            for item in value
        ]
    elseif value isa AbstractDict && (haskey(value, "id") || haskey(value, :id))
        return (
            id = _mcp_to_named_id(get(value, "id", get(value, :id, dep.id))),
            property = String(get(value, "property", get(value, :property, dep.property))),
            value = get(value, "value", get(value, :value, nothing)),
        )
    end
    return (id = dep.id, property = dep.property, value = value)
end

function _mcp_derive_output_ids(pattern::Dict{String, Any}, resolved_inputs::Vector{Any})
    wkeys = [k for (k, v) in pattern if _mcp_is_wildcard_marker(v)]
    isempty(wkeys) && return nothing

    function _sub(item_id)
        d = if item_id isa NamedTuple
            Dict{String, Any}(string(k) => v for (k, v) in pairs(item_id))
        elseif item_id isa AbstractDict
            Dict{String, Any}(string(k) => v for (k, v) in item_id)
        else
            return nothing
        end
        out = copy(pattern)
        for wk in wkeys
            haskey(d, wk) && (out[wk] = d[wk])
        end
        return (; (Symbol(k) => v for (k, v) in out)...)
    end

    for entry in resolved_inputs
        if entry isa AbstractVector && !isempty(entry)
            cids = Any[]
            for item in entry
                sub = _sub(item.id)
                !isnothing(sub) && push!(cids, sub)
            end
            !isempty(cids) && return cids
        elseif entry isa NamedTuple
            sub = _sub(entry.id)
            !isnothing(sub) && return Any[sub]
        end
    end
    return nothing
end

function _mcp_expand_outputs(cbmap::MCPCallbackMap, adapter::MCPCallbackAdapter, resolved_inputs::Vector{Any})
    has_no_output(adapter.cb) && return Any[]
    outputs_list = Any[]
    for o in adapter.cb.dependencies.output
        id_str = dep_id_string(o)
        prop = clean_property_name(o.property)
        pattern = _mcp_parse_wildcard_id(id_str)
        if !isnothing(pattern)
            cids = _mcp_derive_output_ids(pattern, resolved_inputs)
            if isnothing(cids) || isempty(cids)
                cids = Any[
                    _mcp_to_named_id(DashBase.get_props(c)[:id])
                    for c in _mcp_find_matching_components(cbmap.layout, pattern)
                ]
            end
            expanded = Any[(id = cid, property = prop) for cid in cids]
            wtype = _mcp_get_wildcard_type(pattern)
            if wtype == "MATCH" && length(expanded) == 1
                push!(outputs_list, expanded[1])
            else
                push!(outputs_list, expanded)
            end
        else
            push!(outputs_list, (id = o.id, property = prop))
        end
    end
    return outputs_list
end

function _mcp_build_callback_inputs(cbmap::MCPCallbackMap, adapter::MCPCallbackAdapter, kwargs::AbstractDict)
    raw_inputs = adapter.cb.dependencies.input
    raw_state = adapter.cb.dependencies.state
    n_inputs = length(raw_inputs)
    n_deps = n_inputs + length(raw_state)

    flat_vals = Vector{Any}(fill(nothing, n_deps))
    for (i, pname) in enumerate(adapter.param_names)
        if i <= n_deps
            if haskey(kwargs, pname)
                flat_vals[i] = kwargs[pname]
            elseif haskey(kwargs, Symbol(pname))
                flat_vals[i] = kwargs[Symbol(pname)]
            end
        end
    end

    inputs_list = Any[_mcp_expand_dep(dep, flat_vals[i]) for (i, dep) in enumerate(raw_inputs)]
    state_list = Any[_mcp_expand_dep(dep, flat_vals[n_inputs + i]) for (i, dep) in enumerate(raw_state)]
    outputs_list = _mcp_expand_outputs(cbmap, adapter, inputs_list)

    changed_props = String[]
    for entry in inputs_list
        if entry isa NamedTuple && !isnothing(entry.value)
            push!(changed_props, "$(dep_id_string(entry.id)).$(entry.property)")
        elseif entry isa AbstractVector
            for item in entry
                if item isa NamedTuple && !isnothing(item.value)
                    push!(changed_props, "$(dep_id_string(item.id)).$(item.property)")
                end
            end
        end
    end

    return (
        outputs_list = outputs_list,
        inputs_list = inputs_list,
        state_list = state_list,
        changed_props = changed_props,
    )
end

function _mcp_run_callback(
    cbmap::MCPCallbackMap,
    adapter::MCPCallbackAdapter,
    kwargs::AbstractDict,
    request::HTTP.Request,
)::Dict{String, Any}
    built = _mcp_build_callback_inputs(cbmap, adapter, kwargs)
    if is_background(adapter.cb)
        try
            data = _start_background_callback(
                adapter.app,
                adapter.cb,
                adapter.output_sym,
                built.outputs_list,
                built.inputs_list,
                built.state_list,
                built.changed_props,
                request,
            )
            return _mcp_roundtrip_json(data)
        catch err
            throw(MCPCallbackExecutionError("Callback $(adapter.output_id) failed: $(sprint(showerror, err))"))
        end
    end

    response = HTTP.Response(200, ["Content-Type" => "application/json"])
    context = CallbackContext(
        response,
        built.outputs_list,
        built.inputs_list,
        built.state_list,
        built.changed_props;
        request = request,
    )
    try
        cb_result = with_callback_context(context) do
            process_callback_call(
                adapter.app,
                adapter.output_sym,
                built.outputs_list,
                built.inputs_list,
                built.state_list,
            )
        end
        return _mcp_roundtrip_json(cb_result)
    catch err
        throw(MCPCallbackExecutionError("Callback $(adapter.output_id) failed: $(sprint(showerror, err))"))
    end
end

# ---------------------------------------------------------------------------
# Result formatters (mirrors dash/mcp/primitives/tools/results/)
# ---------------------------------------------------------------------------

const _MCP_MAX_TABLE_ROWS = 50

function _mcp_to_markdown_table(rows::AbstractVector; max_rows::Int = _MCP_MAX_TABLE_ROWS)::String
    first_row = rows[1]
    columns = collect(String, keys(first_row))
    total_rows = length(rows)

    lines = String[
        "*$(total_rows) rows × $(length(columns)) columns*",
        "",
        join(columns, " | "),
        join(["---" for _ in columns], " | "),
    ]
    for row in rows[1:min(total_rows, max_rows)]
        cells = [
            replace(replace(string(get(row, col, "")), "|" => "\\|"), "\n" => " ")
            for col in columns
        ]
        push!(lines, join(cells, " | "))
    end
    if total_rows > max_rows
        push!(lines, "\n(… $(total_rows - max_rows) more rows)")
    end
    return join(lines, "\n")
end

function _mcp_format_callback_response(
    cbmap::MCPCallbackMap,
    adapter::MCPCallbackAdapter,
    response_dict::Dict{String, Any},
)::Dict{String, Any}
    content = Any[
        Dict{String, Any}("type" => "text", "text" => JSON3.write(response_dict)),
    ]

    resp = get(response_dict, "response", nothing)
    if resp isa AbstractDict
        for out in _mcp_adapter_outputs(cbmap, adapter)
            comp_map = get(resp, out["component_id"], nothing)
            comp_map isa AbstractDict || continue
            val = get(comp_map, out["property"], nothing)
            if _mcp_role_matches(_MCP_ROLE_TABULAR, out["component_type"], out["property"]) &&
               val isa AbstractVector && !isempty(val) && val[1] isa AbstractDict
                push!(content, Dict{String, Any}("type" => "text", "text" => _mcp_to_markdown_table(val)))
            end
        end
    end

    return Dict{String, Any}(
        "content" => content,
        "structuredContent" => response_dict,
        "isError" => false,
    )
end
