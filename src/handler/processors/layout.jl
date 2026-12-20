layout_data(layout::Component) = layout
layout_data(layout::Union{AbstractVector, Tuple}) = collect(layout)
layout_data(layout::Function) = layout_data(layout())
function process_layout(request::HTTP.Request, state::HandlerState)
    return HTTP.Response(
        200,
        ["Content-Type" => "application/json"],
        body = JSON3.write(layout_data(Hooks.apply_layout(state.app, state.app.layout)))
    )
end
