# MCP resources and resource templates (mirrors dash/mcp/primitives/resources/).

const _MCP_URI_LAYOUT = "dash://layout"
const _MCP_URI_COMPONENTS = "dash://components"
const _MCP_URI_PAGES = "dash://pages"
const _MCP_URI_CLIENTSIDE = "dash://clientside-callbacks"
const _MCP_URI_PAGE_LAYOUT_PREFIX = "dash://page-layout/"
const _MCP_URI_PAGE_LAYOUT_TEMPLATE = "dash://page-layout/{path}"

function _mcp_clientside_callbacks(app::DashApp)::Vector{Dict{String, Any}}
    callbacks = Dict{String, Any}[]
    for cb_sym in sort(collect(keys(app.callbacks)); by = string)
        cb = app.callbacks[cb_sym]
        cb.func isa ClientsideFunction || continue
        outputs = [
            Dict{String, Any}(
                "component_id" => dep_id_string(o),
                "property" => clean_property_name(o.property),
            )
            for o in cb.dependencies.output
        ]
        inputs = [
            Dict{String, Any}(
                "component_id" => dep_id_string(d),
                "property" => d.property,
            )
            for d in cb.dependencies.input
        ]
        state_deps = [
            Dict{String, Any}(
                "component_id" => dep_id_string(d),
                "property" => d.property,
            )
            for d in cb.dependencies.state
        ]
        push!(callbacks, Dict{String, Any}(
            "outputs" => outputs,
            "inputs" => inputs,
            "state" => state_deps,
        ))
    end
    return callbacks
end

function mcp_list_resources(app::DashApp, state::MCPAppState)::Dict{String, Any}
    cfg = state.config
    resources = Dict{String, Any}[]

    if cfg.include_layout
        push!(resources, Dict{String, Any}(
            "uri" => _MCP_URI_LAYOUT,
            "name" => "dash_app_layout",
            "description" => "Full component tree of the Dash app. See dash://components for a compact list of component IDs.",
            "mimeType" => "application/json",
        ))
        push!(resources, Dict{String, Any}(
            "uri" => _MCP_URI_COMPONENTS,
            "name" => "dash_components",
            "description" => "All components with IDs in the app layout. Use get_dash_component with any of these IDs to inspect their properties and values. See dash://layout for the tree structure showing how these components are nested in the page.",
            "mimeType" => "application/json",
        ))
    end

    if cfg.include_pages && !isempty(app.page_registry)
        push!(resources, Dict{String, Any}(
            "uri" => _MCP_URI_PAGES,
            "name" => "dash_app_pages",
            "description" => "List of all pages in this multi-page Dash app with paths, names, titles, and descriptions.",
            "mimeType" => "application/json",
        ))
    end

    if cfg.include_clientside_callbacks && !isempty(_mcp_clientside_callbacks(app))
        push!(resources, Dict{String, Any}(
            "uri" => _MCP_URI_CLIENTSIDE,
            "name" => "dash_clientside_callbacks",
            "description" => "Actions the user can take manually in the browser to affect clientside state. Inputs describe the components that can be changed to trigger an effect. Outputs describe the components that will change in response.",
            "mimeType" => "application/json",
        ))
    end

    return Dict{String, Any}("resources" => resources)
end

function mcp_list_resource_templates(app::DashApp, state::MCPAppState)::Dict{String, Any}
    templates = Dict{String, Any}[]
    if state.config.include_pages && !isempty(app.page_registry)
        push!(templates, Dict{String, Any}(
            "uriTemplate" => _MCP_URI_PAGE_LAYOUT_TEMPLATE,
            "name" => "dash_page_layout",
            "description" => "Component tree for a specific page in the app.",
            "mimeType" => "application/json",
        ))
    end
    return Dict{String, Any}("resourceTemplates" => templates)
end

function _mcp_text_resource_result(uri::AbstractString, text::AbstractString)::Dict{String, Any}
    return Dict{String, Any}(
        "contents" => Any[
            Dict{String, Any}(
                "uri" => String(uri),
                "mimeType" => "application/json",
                "text" => String(text),
            ),
        ],
    )
end

function mcp_read_resource(app::DashApp, state::MCPAppState, uri::AbstractString)::Dict{String, Any}
    cfg = state.config
    uri_str = String(uri)

    if uri_str == _MCP_URI_LAYOUT && cfg.include_layout
        layout = _mcp_resolved_layout(app)
        payload = isnothing(layout) ? "null" : JSON3.write(layout_data(layout))
        return _mcp_text_resource_result(_MCP_URI_LAYOUT, payload)
    end

    if uri_str == _MCP_URI_COMPONENTS && cfg.include_layout
        layout = _mcp_resolved_layout(app)
        components = Dict{String, Any}[]
        for (comp, _) in _mcp_traverse_layout(layout)
            props = DashBase.get_props(comp)
            cid = _mcp_comp_id_str(get(props, :id, nothing))
            isnothing(cid) && continue
            push!(components, Dict{String, Any}(
                "id" => cid,
                "type" => DashBase.get_type(comp),
            ))
        end
        sort!(components; by = c -> c["id"])
        return _mcp_text_resource_result(_MCP_URI_COMPONENTS, JSON3.write(components))
    end

    if uri_str == _MCP_URI_PAGES && cfg.include_pages
        pages = Dict{String, Any}[]
        for (mod_name, page) in app.page_registry
            title_val = get(page, "title", "")
            desc_val = get(page, "description", "")
            push!(pages, Dict{String, Any}(
                "module" => mod_name,
                "path" => string(get(page, "path", "")),
                "name" => string(get(page, "name", "")),
                "title" => title_val isa Function ? string(get(page, "name", "")) : string(title_val),
                "description" => desc_val isa Function ? "" : string(desc_val),
            ))
        end
        return _mcp_text_resource_result(_MCP_URI_PAGES, JSON3.write(pages))
    end

    if uri_str == _MCP_URI_CLIENTSIDE && cfg.include_clientside_callbacks
        data = Dict{String, Any}(
            "description" => "These are actions that the user can take manually in the browser to affect the clientside state. Inputs describe the components that can be changed to trigger an effect. Outputs describe the components that will change in response to the effect.",
            "callbacks" => _mcp_clientside_callbacks(app),
        )
        return _mcp_text_resource_result(_MCP_URI_CLIENTSIDE, JSON3.write(data))
    end

    if startswith(uri_str, _MCP_URI_PAGE_LAYOUT_PREFIX) && cfg.include_pages
        raw_path = uri_str[(ncodeunits(_MCP_URI_PAGE_LAYOUT_PREFIX) + 1):end]
        page_path = startswith(raw_path, "/") ? raw_path : "/" * raw_path
        page_layout = nothing
        found = false
        for page in values(app.page_registry)
            if get(page, "path", nothing) == page_path
                page_layout = get(page, "layout", nothing)
                found = true
                break
            end
        end
        (!found || isnothing(page_layout)) && throw(MCPError(-32602, "Page not found: $(page_path)"))

        resolved = page_layout isa Function ? page_layout() : page_layout
        if resolved isa AbstractVector || resolved isa Tuple
            resolved = html_div(collect(resolved))
        end
        return _mcp_text_resource_result(uri_str, JSON3.write(resolved))
    end

    throw(MCPError(-32602, "Unknown resource URI: $(uri_str)"))
end
