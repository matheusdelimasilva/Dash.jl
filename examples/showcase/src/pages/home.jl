# Home: a simulation that runs in Julia, is drawn in the browser, and can be steered while it runs.

const COLS, ROWS = 336, 176

"Settings for each pattern: how fast the chemical is fed in and removed."
const PATTERNS = Dict("Coral" => (0.0600f0, 0.0620f0), "Maze" => (0.0290f0, 0.0570f0),
                      "Spots" => (0.0350f0, 0.0650f0), "Waves" => (0.0140f0, 0.0450f0))

"Two chemicals that spread and react (the Gray-Scott model)."
mutable struct Reaction
    u::Matrix{Float32}
    v::Matrix{Float32}
    u2::Matrix{Float32}
    v2::Matrix{Float32}
end

function Reaction()
    r = Reaction((ones(Float32, COLS, ROWS) for _ in 1:4)...)
    fill!(r.v, 0)
    for _ in 1:70
        disc!(r, rand(1:COLS), rand(1:ROWS), 4, 0.5f0, 0.25f0)
    end
    return r
end

function disc!(r, x, y, radius, u, v)
    for dx in -radius:radius, dy in -radius:radius
        dx^2 + dy^2 > radius^2 && continue
        i, j = mod1(x + dx, COLS), mod1(y + dy, ROWS)
        r.u[i, j], r.v[i, j] = u, v
    end
end

function advance!(r, pattern, steps)
    feed, kill = get(PATTERNS, pattern, PATTERNS["Coral"])
    for _ in 1:steps
        (; u, v, u2, v2) = r
        @inbounds for j in 1:ROWS
            up, down = j == 1 ? ROWS : j - 1, j == ROWS ? 1 : j + 1
            @simd ivdep for i in 1:COLS
                left, right = ifelse(i == 1, COLS, i - 1), ifelse(i == COLS, 1, i + 1)
                a, b = u[i, j], v[i, j]
                spread_a = u[left, j] + u[right, j] + u[i, up] + u[i, down] - 4a
                spread_b = v[left, j] + v[right, j] + v[i, up] + v[i, down] - 4b
                reaction = a * b * b
                u2[i, j] = a + 0.16f0 * spread_a - reaction + feed * (1 - a)
                v2[i, j] = b + 0.08f0 * spread_b + reaction - (feed + kill) * b
            end
        end
        r.u, r.u2, r.v, r.v2 = u2, u, v2, v
    end
end

picture(r) = base64encode(UInt8[round(UInt8, 255 * clamp(2.6f0 * x, 0, 1)) for x in vec(r.v)])

const NEWS = [
    ("Run long jobs without freezing the app", "/jobs", "One heavy callback held up everyone's clicks.",
     "Heavy work runs in the background, with a progress bar and a Cancel button."),
    ("Show results while they are being computed", "/live", "Nothing appeared until the callback returned.",
     "Send each step to the page as soon as you have it."),
    ("Change one part of a big chart", "/updates", "You sent the whole chart back, every time.",
     "Send only the part that changed."),
    ("Let several callbacks update the same thing", "/callbacks", "An error: one output, one callback.",
     "Any number of callbacks can share an output, and any callback can update anything on the page."),
    ("Build apps with many pages", "/pages", "You wrote your own routing.",
     "Register pages. Addresses can carry values, and each page has its own title and link preview."),
    ("Use new components", "/components", "Components from 2023.",
     "A real data grid, richer dropdowns, clicks anywhere in a chart, and more."),
    ("Make your own components", "/custom", "Possible, but tied to an older React and hard to wire up.",
     "Reusable Julia widgets with one callback for all copies, or one JavaScript file on React 18."),
    ("Let scripts and AI assistants use your app", "/connect", "Only a browser could use a callback.",
     "The same function can answer the page, a script and an AI assistant."),
]

home_layout(; _...) = html_article(className = "page home", [
    html_section(className = "hero", [
        field_canvas(id = "field", cols = COLS, rows = ROWS, awake = true,
                     label = "A living pattern computed in Julia. Draw on it to cut through it."),
        html_div(className = "hero-text", [
            html_h1("What's new in Dash.jl"),
            html_p("This pattern is a simulation running in Julia right now, sent to your browser picture by picture. " *
                   "Draw on it and it grows back. Switch the pattern while it runs."),
            html_div(className = "hero-controls", [
                dcc_radioitems(id = "pattern", options = ["Coral", "Maze", "Spots", "Waves"], value = "Coral",
                               inline = true, className = "segments"),
                button("Pause", "pause"; kind = "light"),
                button("Start over", "restart"; kind = "light"),
            ]),
            html_p("Connecting to Julia…", id = "field-status", className = "hero-status", role = "status"),
        ]),
    ]),
    html_div(className = "home-body", [
        how("field",
            "This is a **WebSocket callback**: one callback that stays open and talks to the page in both directions. " *
            "It pushes each picture with `ws_set_prop`, and reads the controls with `ws_get_prop` while it runs, so " *
            "switching the pattern does not restart anything. The canvas sets its `ready` prop when it appears, and that starts the callback. In 1.5 a callback got its inputs once, at the start.",
            code("field"),
            "**Good to know**\n\n" *
            "- Start Julia with several threads (`julia -t auto`) so the loop never holds up other visitors.\n" *
            "- WebSocket callbacks need `run_server`, and accept connections only from your own site unless you list " *
            "others in `dash(websocket_allowed_origins = [...])`.\n" *
            "- The picture is drawn by a small custom component. See [Your own components](/custom).";
            label = "How the simulation is built"),
        html_h2("What you can do now"),
        html_p("Each page has a working demo. If you want to build it yourself, open “How to build this” underneath: " *
               "the code shown there is the code that is running."),
        html_ul(className = "news", [
            html_li([
                html_h3(dcc_link(title, href = path)),
                html_p([html_b("In 1.5 "), then], className = "then"),
                html_p([html_b("Now "), now], className = "now"),
            ]) for (title, path, then, now) in NEWS
        ]),
        html_p(["Already have a 1.5 app? It should keep working as it is. ", dcc_link("See what to check when upgrading", href = "/upgrade"), "."]),
    ]),
])

function home_callbacks!(app)
    # [field]
    callback!(app, Input("field", "ready"); websocket = true, persistent = true) do ready
        ready === true || return nothing
        ws = websocket_context()
        isnothing(ws) && return set_props("field-status", (children = "This browser does not support live callbacks.",))
        read(id, prop) = ws_get_prop(ws, id, prop; timeout = 10)
        show(id, prop, value) = ws_set_prop(ws, id, prop, value)

        reaction, last_stroke, restarts, frames = Reaction(), 0, 0, 0
        advance!(reaction, "Coral", 3000)
        me = string(rand(UInt32))      # leaving the page and coming back starts a new run,
        show("field", "run", me)       # and tells the old one to stop

        while !ws.is_shutdown && read("field", "run") == me
            pattern = read("pattern", "value")            # the controls, as they are right now
            paused = isodd(something(read("pause", "n_clicks"), 0))
            if paused || read("field", "awake") == false
                show("field-status", "children", paused ? "Paused" : "Resting")
                sleep(0.2)
                continue
            end

            clicks = something(read("restart", "n_clicks"), 0)
            clicks == restarts || (reaction = Reaction(); restarts = clicks)
            for (n, x, y) in something(read("field", "strokes"), ())
                n > last_stroke && disc!(reaction, x + 1, y + 1, 7, 1.0f0, 0.0f0)
                last_stroke = max(last_stroke, n)
            end

            took = @elapsed advance!(reaction, pattern, 14)
            show("field", "frame", picture(reaction))     # push the next picture
            frames += 1
            frames % 60 == 0 && disc!(reaction, rand(1:COLS), rand(1:ROWS), 5, 0.5f0, 0.25f0)
            frames % 15 == 1 && show("field-status", "children",
                @sprintf("Julia computes each picture in %.1f ms. %d sent so far.", 1000took, frames))
            sleep(max(0.001, 1 / 30 - took))
        end
    end
    # [/field]

    callback!("n => n % 2 ? 'Resume' : 'Pause'", app, Output("pause", "children"), Input("pause", "n_clicks"))
end
