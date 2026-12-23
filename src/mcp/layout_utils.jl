# Layout traversal, component lookup, HTML label discovery, and wildcard ID matching for MCP.

const _MCP_WILDCARD_VALUES = Set(["ALL", "MATCH", "ALLSMALLER"])

function _mcp_resolved_layout(app::DashApp)
    raw = get_layout(app)
    isnothing(raw) && return nothing
    resolved = Hooks.apply_layout(app, raw)
    return resolved isa Function ? resolved() : resolved
end

# Layouts to search for a callback's components. The live layout comes first, so its current values
# win. `validation_layout` adds components that are only rendered later, such as page content.
# Pages does not build it under `suppress_callback_exceptions`, so collect the pages here.
function _mcp_search_layout(app::DashApp)
    live = _mcp_resolved_layout(app)
    extra = app.validation_layout
    if isnothing(extra) && app.use_pages
        extra = _build_pages_validation_layout(app, nothing)
    end
    extra isa Function && (extra = extra())
    return isnothing(extra) ? live : Any[live, extra]
end

function _mcp_comp_id_str(id)::Union{Nothing, String}
    isnothing(id) && return nothing
    if id isa AbstractString
        return String(id)
    elseif id isa NamedTuple
        return sorted_json(id)
    elseif id isa AbstractDict
        return sorted_json((; (Symbol(k) => v for (k, v) in id)...))
    else
        return string(id)
    end
end

function _mcp_walk_value!(out::Vector{Tuple{Component, Vector{Component}}}, value, ancestors::Vector{Component})
    if value isa Component
        push!(out, (value, copy(ancestors)))
        next_anc = vcat(ancestors, Component[value])
        props = DashBase.get_props(value)
        if haskey(props, :children)
            _mcp_walk_value!(out, props[:children], next_anc)
        end
        for (k, v) in props
            k === :children && continue
            if v isa Component || v isa AbstractVector || v isa Tuple || v isa AbstractDict
                _mcp_walk_value!(out, v, next_anc)
            end
        end
    elseif value isa Remounted
        _mcp_walk_value!(out, getfield(value, :component), ancestors)
    elseif value isa AbstractVector || value isa Tuple
        for item in value
            _mcp_walk_value!(out, item, ancestors)
        end
    elseif value isa AbstractDict
        for v in values(value)
            if v isa Component || v isa AbstractVector || v isa Tuple || v isa AbstractDict
                _mcp_walk_value!(out, v, ancestors)
            end
        end
    end
    return out
end

function _mcp_traverse_layout(layout)::Vector{Tuple{Component, Vector{Component}}}
    out = Tuple{Component, Vector{Component}}[]
    isnothing(layout) && return out
    _mcp_walk_value!(out, layout, Component[])
    return out
end

function _mcp_find_component(layout, target_id::AbstractString)::Union{Nothing, Component}
    isnothing(layout) && return nothing
    for (comp, _) in _mcp_traverse_layout(layout)
        props = DashBase.get_props(comp)
        cid = _mcp_comp_id_str(get(props, :id, nothing))
        if !isnothing(cid) && cid == target_id
            return comp
        end
    end
    return nothing
end

function _mcp_is_wildcard_marker(v)::Bool
    return (v isa AbstractVector || v isa Tuple) && length(v) == 1 && (v[1] isa AbstractString) && (v[1] in _MCP_WILDCARD_VALUES)
end

function _mcp_parse_wildcard_id(id_str::AbstractString)::Union{Nothing, Dict{String, Any}}
    startswith(id_str, "{") || return nothing
    parsed = try
        _mcp_plain_json(JSON3.read(id_str))
    catch
        return nothing
    end
    parsed isa Dict{String, Any} || return nothing
    any(_mcp_is_wildcard_marker, values(parsed)) || return nothing
    return parsed
end

function _mcp_get_wildcard_type(pattern::Dict{String, Any})::Union{Nothing, String}
    for v in values(pattern)
        if _mcp_is_wildcard_marker(v)
            return String(v[1])
        end
    end
    return nothing
end

function _mcp_id_matches_pattern(comp_id_dict::Dict{String, Any}, pattern::Dict{String, Any})::Bool
    keys(comp_id_dict) == keys(pattern) || return false
    for (k, pv) in pattern
        _mcp_is_wildcard_marker(pv) && continue
        get(comp_id_dict, k, nothing) == pv || return false
    end
    return true
end

function _mcp_find_matching_components(layout, pattern::Dict{String, Any})::Vector{Component}
    matches = Component[]
    isnothing(layout) && return matches
    seen = Set{String}() # a component can be in both the live and the validation layout
    for (comp, _) in _mcp_traverse_layout(layout)
        props = DashBase.get_props(comp)
        raw_id = get(props, :id, nothing)
        comp_id_dict = if raw_id isa NamedTuple
            Dict{String, Any}(string(k) => v for (k, v) in pairs(raw_id))
        elseif raw_id isa AbstractDict
            Dict{String, Any}(string(k) => v for (k, v) in raw_id)
        else
            nothing
        end
        isnothing(comp_id_dict) && continue
        if _mcp_id_matches_pattern(comp_id_dict, pattern)
            key = _mcp_comp_id_str(raw_id)
            key in seen && continue
            push!(seen, key)
            push!(matches, comp)
        end
    end
    return matches
end

function _mcp_extract_text(value)::String
    if value isa AbstractString
        return strip(String(value))
    elseif value isa Number || value isa Bool
        return string(value)
    elseif value isa Component
        props = DashBase.get_props(value)
        return haskey(props, :children) ? _mcp_extract_text(props[:children]) : ""
    elseif value isa AbstractVector || value isa Tuple
        parts = String[]
        for item in value
            t = _mcp_extract_text(item)
            !isempty(t) && push!(parts, t)
        end
        return join(parts, " ")
    else
        return ""
    end
end

function _mcp_component_label_map(layout)::Dict{String, Vector{String}}
    labels = Dict{String, Vector{String}}()
    isnothing(layout) && return labels

    for (comp, ancestors) in _mcp_traverse_layout(layout)
        props = DashBase.get_props(comp)
        if DashBase.get_type(comp) == "Label"
            html_for = get(props, :htmlFor, nothing)
            if !isnothing(html_for)
                text = _mcp_extract_text(comp)
                if !isempty(text)
                    target = _mcp_comp_id_str(html_for)
                    if !isnothing(target)
                        arr = get!(labels, target, String[])
                        text in arr || push!(arr, text)
                    end
                end
            end
        end

        cid = _mcp_comp_id_str(get(props, :id, nothing))
        if !isnothing(cid)
            for anc in reverse(ancestors)
                DashBase.get_type(anc) == "Label" || continue
                text = _mcp_extract_text(anc)
                if !isempty(text)
                    arr = get!(labels, cid, String[])
                    text in arr || push!(arr, text)
                end
                break
            end
        end
    end
    return labels
end
