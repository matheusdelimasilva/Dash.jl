const _TS = CodecZlib.TranscodingStreams

"""
    max_payload_size() -> Int

Return the maximum allowed decompressed callback payload size in bytes.
Configured via `DASH_MAX_PAYLOAD_SIZE_MB` (default: 64 MB), matching Python Dash's
`_compression.MAX_PAYLOAD_SIZE`.
"""
function max_payload_size()::Int
    raw = get(ENV, "DASH_MAX_PAYLOAD_SIZE_MB", "64")
    mb = tryparse(Int, strip(raw))
    (isnothing(mb) || mb <= 0) && return 64 * 1024 * 1024
    return mb * 1024 * 1024
end

"""
    decompress_payload(data::AbstractVector{UInt8}; max_size::Integer = max_payload_size())

Decompress a gzip-compressed UTF-8 JSON callback request body and parse it with `JSON3.read`.

Enforces a streaming maximum decompressed size guard (`max_size`, default 64 MB via
`DASH_MAX_PAYLOAD_SIZE_MB`) and rejects truncated streams, unexpected trailing bytes,
invalid UTF-8, and invalid JSON by throwing [`PayloadDecompressionError`](@ref).
"""
function decompress_payload(data::AbstractVector{UInt8}; max_size::Integer = max_payload_size())
    limit = Int(max_size)
    limit < 0 && throw(PayloadDecompressionError("Failed to decompress callback payload: max_size must be non-negative."))

    bytes = data isa Vector{UInt8} ? data : Vector{UInt8}(data)
    codec = CodecZlib.GzipDecompressor()
    _TS.initialize(codec)
    try
        err = _TS.Error()
        code = _TS.startproc(codec, :read, err)
        code === :error && throw(err[])

        out = IOBuffer()
        chunk_size = min(max(limit + 1, 1), 32768)
        out_chunk = Vector{UInt8}(undef, chunk_size)
        in_pos = 1
        in_len = length(bytes)
        total = 0
        eof_reached = false

        while true
            in_avail = in_len - in_pos + 1
            in_mem = in_avail > 0 ? _TS.Memory(pointer(bytes, in_pos), in_avail) : _TS.Memory(C_NULL, 0)
            out_mem = _TS.Memory(pointer(out_chunk), length(out_chunk))
            Δin, Δout, code = GC.@preserve bytes out_chunk begin
                _TS.process(codec, in_mem, out_mem, err)
            end
            in_pos += Δin
            if Δout > 0
                total += Δout
                if total > limit
                    throw(PayloadDecompressionError("Decompressed callback payload is too large."))
                end
                write(out, view(out_chunk, 1:Δout))
            end
            if code === :end
                eof_reached = true
                break
            elseif code === :error
                throw(err[])
            elseif Δin == 0 && Δout == 0
                break
            end
        end

        if !eof_reached
            throw(PayloadDecompressionError("Incomplete gzip callback payload."))
        end
        if in_pos <= in_len
            throw(PayloadDecompressionError("Unexpected data after gzip callback payload."))
        end

        raw_json = take!(out)
        if !isvalid(String, raw_json)
            throw(PayloadDecompressionError("Decompressed callback payload is not valid UTF-8."))
        end
        return JSON3.read(String(raw_json))
    catch e
        e isa PayloadDecompressionError && rethrow(e)
        throw(PayloadDecompressionError("Failed to decompress callback payload: $(sprint(showerror, e))"))
    finally
        _TS.finalize(codec)
    end
end

function _is_gzip_encoded(request::HTTP.Request)::Bool
    enc = HTTP.header(request, "Content-Encoding", "")
    return !isempty(enc) && occursin("gzip", lowercase(enc))
end

function _read_callback_body(request::HTTP.Request)
    cached = get(request.context, :_dash_decoded_body, nothing)
    !isnothing(cached) && return cached

    parsed = if _is_gzip_encoded(request)
        decompress_payload(request.body)
    else
        try
            JSON3.read(String(request.body))
        catch
            throw(InvalidCallbackRequestError("The request body is not valid JSON."))
        end
    end
    parsed isa JSON3.Object ||
        throw(InvalidCallbackRequestError("The request body must be a JSON object."))
    request.context[:_dash_decoded_body] = parsed
    return parsed
end
