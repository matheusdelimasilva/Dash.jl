# Correct Dash behaviour that the baseline Dash.jl (1.5.1) gets wrong.
# See KNOWN_ISSUES.md. These are reported, not failed, unless DASHAPP_STRICT=true.

@testset "known issues" begin
    # Dash.jl builds the callback argument list with `vcat(inputs, states)`, which
    # promotes element types: an Int input plus a Bool state turns the Bool into 1,
    # so the standard toggle pattern `!is_open` throws a MethodError.
    for (out, input, state) in [("sidebar-collapse.is_open", "sidebar-toggle.n_clicks", "sidebar-collapse.is_open"),
                                ("bs-collapse.is_open", "bs-collapse-btn.n_clicks", "bs-collapse.is_open"),
                                ("bs-fade.is_in", "bs-fade-btn.n_clicks", "bs-fade.is_in"),
                                ("bs-offcanvas.is_open", "bs-offcanvas-open.n_clicks", "bs-offcanvas.is_open")]
        known_issue("Bool State keeps its type next to an Int Input ($out)") do
            s, r = callback(out; inputs = Dict(input => 1), state = Dict(state => false))
            id, prop = split(out, ".")
            s == 200 && resp(r, id, prop) == true
        end
    end

    # Dash.jl's mime_by_path only knows .js, .css and .map. Other files get whatever
    # HTTP.jl sniffs from the bytes: fine for PNG, but SVG becomes text/plain and
    # browsers refuse to render it in an <img>.
    known_issue("asset logo.svg is served with Content-Type image/svg+xml") do
        startswith(HTTP.header(http_get("/assets/logo.svg"), "Content-Type"), "image/svg+xml")
    end

    # Dash.TableFormat.money refers to `Symbol.yes` instead of `DSymbol.yes`.
    known_issue("Dash.TableFormat.money(2) builds a Format") do
        f = Dash.TableFormat.money(2)
        JSON3.read(JSON3.write(f))[:specifier] == "\$,.2f"
    end
end
