# Health endpoint, plain HTTP API endpoints (`_register_api_endpoint!`) and route hooks (`Hooks.route`).

process_health(request::HTTP.Request, state::HandlerState) =
    HTTP.Response(200, ["Content-Type" => "text/plain"], body = "OK")

_plain_json(x::JSON3.Object) = Dict{String, Any}(string(k) => _plain_json(v) for (k, v) in pairs(x))
_plain_json(x::JSON3.Array) = Any[_plain_json(v) for v in x]
_plain_json(x) = x

function _call_api_function(func, data)
    isnothing(data) && return func()
    if data isa AbstractVector
        return func(data...)
    end
    isempty(data) && return func()
    ms = collect(methods(func))
    if length(ms) == 1 && !ms[1].isva
        names = Symbol[Symbol(n) for n in Base.method_argnames(ms[1])[2:end]]
        if length(names) == length(data) && all(k -> Symbol(k) in names, keys(data))
            return func((data[String(n)] for n in names)...)
        end
    end
    return func(; (Symbol(k) => v for (k, v) in data)...)
end

function _api_json_response(status::Int, payload)
    return HTTP.Response(status, ["Content-Type" => "application/json"], body = JSON3.write(payload))
end

function process_api_endpoint(func)
    return function (request::HTTP.Request, state::HandlerState)
        body = String(request.body)
        data = nothing
        if !isempty(strip(body))
            try
                data = _plain_json(JSON3.read(body))
            catch
                return _api_json_response(400, Dict("error" => "Invalid JSON body"))
            end
        end
        if !(isnothing(data) || data isa AbstractVector || data isa AbstractDict)
            return _api_json_response(400, Dict("error" => "The JSON body must be an object or an array"))
        end
        return _api_json_response(200, _call_api_function(func, data))
    end
end

_hook_response(r::HTTP.Response) = r
_hook_response(::Nothing) = HTTP.Response(204)
_hook_response(s::AbstractString) = HTTP.Response(200, ["Content-Type" => "text/html; charset=utf-8"], body = String(s))
_hook_response(x) = _api_json_response(200, x)

function process_hook_route(func)
    return function (request::HTTP.Request, state::HandlerState; vars...)
        result = if hasmethod(func, Tuple{HTTP.Request})
            func(request; vars...)
        else
            func(request, state.app; vars...)
        end
        return _hook_response(result)
    end
end
