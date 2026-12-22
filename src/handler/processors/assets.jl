"""
    _resolve_asset_path(assets_root, file_path) -> Union{String, Nothing}

Path of the requested asset below `assets_root`, or `nothing` when `file_path` could name a file
outside it (a `..` segment or a drive prefix). Leading slashes never make the path absolute.
The check is on the requested path only, so links placed inside the assets folder keep working.
"""
function _resolve_asset_path(assets_root::AbstractString, file_path::AbstractString)
    segments = split(file_path, ['/', '\\']; keepempty = false)
    isempty(segments) && return nothing
    any(s -> s == ".." || !isempty(first(splitdrive(s))), segments) && return nothing
    return joinpath(assets_root, segments...)
end

function process_assets(request::HTTP.Request, state::HandlerState; file_path::AbstractString)
    app = state.app
    filename = _resolve_asset_path(get_assets_path(app), file_path)
    (isnothing(filename) || !isfile(filename)) && return HTTP.Response(404)
    try
        headers = Pair{String,String}[]
        mimetype = mime_by_path(filename)
        !isnothing(mimetype) && push!(headers, "Content-Type" => mimetype)
        file_contents = read(filename)
        return HTTP.Response(200, headers;body = file_contents)
    catch
        return HTTP.Response(404)
    end

end
