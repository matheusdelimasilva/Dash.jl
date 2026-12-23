# Connect: one function that answers the page, a script and an AI assistant.

# [deflection]
"How far a steel beam (100 x 200 mm section) sags in the middle under a load."
function deflection(load::Real, span::Real)
    stiffness = 210e9 * 0.1 * 0.2^3 / 12                     # N·m²
    sag = 1000 * (1000load) * span^3 / (48 * stiffness)      # mm
    return "$(round(sag; digits = 2)) mm"
end
# [/deflection]

lane(title, text, id, body...) = html_div(className = "lane", [html_h3(title), html_p(text), body..., html_pre("Not asked yet", id = id, className = "answer")])

connect_layout(; _...) = page(
    "Let scripts and AI assistants use your app",
    "Your callbacks already know the answers. Now they can give them to more than a web page.",
    feature(
        "One function, three ways in",
        "How far does a steel beam sag? Set the load and the length, then ask. All three answers come from the same Julia function.",
        html_div(className = "controls", [
            field("Load (kN)", dcc_input(id = "load", type = "number", value = 40, min = 0)),
            field("Length (m)", dcc_input(id = "span", type = "number", value = 6, min = 0)),
            button("Ask all three ways", "ask"),
        ]),
        html_div(className = "lanes", [
            lane("The page", "An ordinary callback, updated as you type.", "sag", html_pre("Input: load, span", className = "request")),
            lane("A script", "A plain web request with JSON.", "script-answer", html_pre("", id = "script-request", className = "request")),
            lane("An AI assistant", "A request in MCP, the format assistants such as Claude use to call tools.", "ai-answer", html_pre("", id = "ai-request", className = "request")),
        ]);
        then = "Only the page could run a callback. For a script you built and deployed a second service.",
        now = "One option gives a callback its own address. One line offers a function to AI assistants.",
        how = how("connect",
            "The calculation is an ordinary function:",
            code("deflection"),
            "**For scripts**, add `api_endpoint` to the callback. **For AI assistants**, turn on MCP and offer the function as a tool:",
            code("connect"),
            "Try it from a terminal while the app is running:",
            code_text("""curl http://127.0.0.1:8060/api/deflection -H "Content-Type: application/json" -d '{"load": 40, "span": 6}'"""; id = "curl", lang = "bash"),
            "To give the tool to Claude Code:",
            code_text("claude mcp add --transport http beams http://127.0.0.1:8060/_mcp"; id = "claude", lang = "bash"),
            "Any other assistant that supports MCP over HTTP can use the same address.\n\n**Good to know**\n\n" *
            "- Neither address asks for a password. If your app is not public, protect them the way you protect the app.\n" *
            "- An assistant gets the answer, but does not change what people see in their browser.\n" *
            "- By default MCP offers your callbacks as tools without any extra code. This app turns that off and offers one function, " *
            "so it is clear exactly what an assistant can use."),
    ),
    feature(
        "Addresses of your own",
        "Monitoring tools want to know if the app is alive. Other programs may want a bit of data. Neither needs a page.",
        html_div(className = "controls", [
            button("Ask /health", "ask-health"; kind = "quiet"), button("Ask /status", "ask-status"; kind = "quiet"),
        ]),
        html_pre("Not asked yet", id = "route-answer", className = "answer");
        then = "Adding an address meant reaching into the web server underneath Dash.",
        now = "`health_endpoint` and `Dash.Hooks.route` are part of Dash.",
        how = how("routes",
            "Pass `health_endpoint = \"health\"` to `dash(...)` for a simple “OK”. For anything else, add a route. Whatever it returns is sent as JSON.",
            code("status-route"),
            code("status-hook"; title = "Before creating the app"),
            "Hooks do more than routes. A package can use them to add a footer, a stylesheet or a callback to every app that loads it: " *
            "see `Dash.Hooks.layout`, `Dash.Hooks.stylesheet` and `Dash.Hooks.callback`."),
    ),
)

# [status-route]
const STARTED = Ref(time())

status(request) = (app = "Dash.jl showcase", threads = Threads.nthreads(), uptime_seconds = round(Int, time() - STARTED[]))
# [/status-route]

function connect_callbacks!(app)
    # [connect]
    callback!(app, Output("sag", "children"), Input("load", "value"), Input("span", "value");
              api_endpoint = "/api/deflection", on_error = _ -> "Enter both numbers") do load, span
        deflection(load, span)
    end

    enable_mcp!(app)
    configure_mcp!(app; include_callbacks = false, include_layout = false)   # offer only what is listed here
    mcp_tool!(deflection, app, "beam_deflection";
              description = "How far a steel beam sags. load in kN, span in m.")
    # [/connect]

    callback!(ClientsideFunction("showcase", "askAll"), app,
              Output("script-request", "children"), Output("ai-request", "children"),
              Output("script-answer", "children"), Output("ai-answer", "children"),
              Input("ask", "n_clicks"), State("load", "value"), State("span", "value"))
    callback!(ClientsideFunction("showcase", "askRoute"), app, Output("route-answer", "children"),
              Input("ask-health", "n_clicks"), Input("ask-status", "n_clicks"); prevent_initial_call = true)
end
