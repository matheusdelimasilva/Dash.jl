function _resolve_registered_resource(registered_files::Dict{String, NamespaceFiles}, namespace::AbstractString, relative_path::AbstractString)
    rel = lstrip(String(relative_path), ['/', '\\'])
    if haskey(registered_files, namespace)
        ns_files = registered_files[namespace]
        if rel in ns_files.files
            return (ns_files.base_path, rel)
        end
    end
    # Dash 4.5.2 renderer defaults window._dashPlotlyJSURL to plotly/package_data/plotly.min.js;
    # fall back to the bundled dash/dcc/plotly.min.js when plotly isn't registered separately.
    if namespace == "plotly" && rel == "package_data/plotly.min.js" && haskey(registered_files, "dash")
        dash_files = registered_files["dash"]
        if "dcc/plotly.min.js" in dash_files.files
            return (dash_files.base_path, "dcc/plotly.min.js")
        end
    end
    # Allow dash/dash-renderer/... lookups to resolve against dash_renderer_deps as well.
    if namespace == "dash" && startswith(rel, "dash-renderer/") && haskey(registered_files, "dash_renderer")
        renderer_files = registered_files["dash_renderer"]
        if rel in renderer_files.files
            return (renderer_files.base_path, rel)
        end
    end
    return nothing
end

function process_resource(request::HTTP.Request, state::HandlerState; namespace::AbstractString, path::AbstractString)
    (relative_path, is_fp) = parse_fingerprint_path(path)
    resolved = _resolve_registered_resource(state.cache.resources.files, namespace, relative_path)
    if isnothing(resolved)
        #TODO Exception like in python
        return HTTP.Response(404)
    end
    (base_path, resolved_path) = resolved
    filepath = joinpath(base_path, resolved_path)

    try
        headers = Pair{String,String}[]
        file_contents = read(filepath)
        mimetype = mime_by_path(resolved_path)
        !isnothing(mimetype) && push!(headers, "Content-Type" => mimetype)
        if is_fp
            push!(headers,
                "Cache-Control" => "public, max-age=31536000" # 1 year
            )
        else
            etag = bytes2hex(MD5.md5(file_contents))
            push!(headers, "ETag" => etag)
            request_etag = HTTP.header(request, "If-None-Match", "")
            request_etag == etag && return HTTP.Response(304)
        end
        return HTTP.Response(200, headers; body = file_contents)

    catch e
        !(e isa SystemError) && rethrow(e)
        #TODO print to log
        return HTTP.Response(404)
    end
end
