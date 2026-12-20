function _make_dcc_logoutbutton(;
        id = nothing,
        label = "Logout",
        logout_url = nothing,
        style = nothing,
        method = "post",
        className = nothing,
        loading_state = nothing,
        kwargs...
    )
    if !isnothing(loading_state)
        @warn "`loading_state` prop on `dcc_logoutbutton` was removed in Dash 3/4 and is ignored." maxlog = 1
    end

    button_kwargs = Dict{Symbol, Any}(:type => "submit")
    !isnothing(id) && (button_kwargs[:id] = id)
    !isnothing(className) && (button_kwargs[:className] = className)
    !isnothing(style) && (button_kwargs[:style] = style)
    for (k, v) in pairs(kwargs)
        button_kwargs[k] = v
    end

    form_kwargs = Dict{Symbol, Any}(
        :method => isnothing(method) ? "post" : method,
        :className => "dash-logout-frame"
    )
    !isnothing(logout_url) && (form_kwargs[:action] = logout_url)

    return html_form(html_button(label; button_kwargs...); form_kwargs...)
end

macro place_compat_components()
    if !isdefined(__module__, :dcc_logoutbutton)
        return esc(quote
            export dcc_logoutbutton

            """
                dcc_logoutbutton(; kwargs...)

            Compatibility wrapper for the `dcc_logoutbutton` component removed in Dash 3/4.
            Renders an `html_form` submitting to `logout_url` via `method` (default `"post"`)
            containing a submit `html_button` with `label` (default `"Logout"`).
            """
            dcc_logoutbutton(; kwargs...) = _make_dcc_logoutbutton(; kwargs...)
        end)
    end
    return nothing
end
