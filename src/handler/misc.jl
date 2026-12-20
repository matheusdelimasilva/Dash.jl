const _MIME_BY_EXT = Dict{String, String}(
    ".js" => "application/javascript",
    ".mjs" => "application/javascript",
    ".css" => "text/css",
    ".map" => "application/json",
    ".json" => "application/json",
    ".svg" => "image/svg+xml",
    ".png" => "image/png",
    ".jpg" => "image/jpeg",
    ".jpeg" => "image/jpeg",
    ".gif" => "image/gif",
    ".webp" => "image/webp",
    ".ico" => "image/x-icon",
    ".woff" => "font/woff",
    ".woff2" => "font/woff2",
    ".ttf" => "font/ttf",
    ".otf" => "font/otf",
    ".html" => "text/html",
    ".htm" => "text/html",
    ".txt" => "text/plain",
    ".wasm" => "application/wasm",
)

function mime_by_path(path)
    ext = lowercase(splitext(path)[2])
    return get(_MIME_BY_EXT, ext, nothing)
end
