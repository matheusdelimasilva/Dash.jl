function process_index(request::HTTP.Request, state::HandlerState)
    get_cache(state).need_recache && rebuild_cache!(state)
    app = state.app
    if app.use_pages
        redirect_target = _lookup_redirect_for_request(app, request)
        if !isnothing(redirect_target)
            return HTTP.Response(301, ["Location" => redirect_target])
        end
        return HTTP.Response(
            200,
            ["Content-Type" => "text/html"],
            body = index_page(app, state.cache.resources; request = request)
        )
    end
    return HTTP.Response(
        200,
        ["Content-Type" => "text/html"],
        body = state.cache.index_string
        )
end
