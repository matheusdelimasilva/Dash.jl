# 404 page, rendered by the router for any unknown pathname.

function not_found_layout(pathname)
    return html_div(id = "not-found", className = "text-center py-5") do
        html_h1("404", className = "display-1 fw-bold text-muted"),
        html_p(["No page at ", html_code(string(pathname)), "."], className = "lead"),
        dbc_button([html_i(className = "bi bi-house me-1"), "Back home"], href = "/", color = "primary",
                   id = "not-found-home")
    end
end
