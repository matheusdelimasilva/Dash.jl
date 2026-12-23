# Live results: the same fit, once as an ordinary callback and once as a streaming callback.

const FIT_X = collect(range(0, 10, length = 160))
ringing(p, x) = p[1] * exp(-p[2] * x) * cos(p[3] * x + p[4])

"A new noisy measurement of something that rings and dies away."
function measurement(seed)
    rng = Xoshiro(seed)
    truth = (2.0 + rand(rng), 0.18 + 0.15rand(rng), 2.2 + 0.5rand(rng), 0.6rand(rng))
    return [ringing(truth, x) + 0.16randn(rng) for x in FIT_X]
end

"One careful step towards a better fit (damped Gauss-Newton)."
function improve(p, y)
    slope(k) = (q = copy(p); q[k] += 1e-5; [(ringing(q, x) - ringing(p, x)) / 1e-5 for x in FIT_X])
    J = reduce(hcat, slope.(1:4))
    r = y .- ringing.(Ref(p), FIT_X)
    return p .+ 0.16 .* ((J'J + 0.5I) \ (J'r))
end

fit_curve(p) = round.(ringing.(Ref(p), FIT_X); digits = 4)
fit_error(p, y) = sqrt(sum(abs2, y .- ringing.(Ref(p), FIT_X)) / length(y))
const FIRST_GUESS, FIT_STEPS = [1.2, 0.05, 2.0, 0.9], 36

fit_figure(y, p) = (
    data = [
        (x = FIT_X, y = round.(y; digits = 3), mode = "markers", marker = (size = 6, color = "#a9b7ac"), name = "Measured", type = "scatter"),
        (x = FIT_X, y = fit_curve(p), mode = "lines", line = (width = 3, color = GREEN), name = "Fitted curve", type = "scatter"),
    ],
    layout = chart_layout(xtitle = "Time (s)", ytitle = "Displacement (mm)", showlegend = true,
                          yaxis = (range = [-3.4, 3.4],), legend = (orientation = "h", x = 1, xanchor = "right", y = 1.12)),
)

live_layout(; _...) = page(
    "Show results while they are being computed",
    "Some work takes a few seconds and has something worth showing along the way: a fit that converges, a search, " *
    "text being written. You no longer have to wait for the end to put it on the page.",
    feature(
        "The same fit, two ways",
        "Both charts fit a curve to the same noisy measurement in $FIT_STEPS steps. The work is identical. " *
        "Each step is slowed to a tenth of a second so you can follow it.",
        button("Run both fits", "fit-run"),
        html_div(className = "versus", [
            html_div([
                html_h3("Ordinary callback"),
                html_p("Waiting for you to press the button.", id = "fit-old-note", className = "note", role = "status"),
                chart("fit-old", fit_figure(measurement(0), FIRST_GUESS)),
            ]),
            html_div([
                html_h3("Streaming callback"),
                html_p("Waiting for you to press the button.", id = "fit-new-note", className = "note", role = "status"),
                chart("fit-new", fit_figure(measurement(0), FIRST_GUESS)),
            ]),
        ]);
        then = "A callback could only answer once, at the end. Showing progress meant storing it on the server and polling with a timer.",
        now = "Add `stream = true` and call `emit` as often as you like. Each call updates the page.",
        how = how("stream",
            "Add `stream = true`. Your function then receives `emit` as its first argument, and everything you pass to it " *
            "goes to the page immediately. Here each step sends only the new curve and a line of text, not the whole chart.",
            code("fit-stream"),
            "The ordinary version, for comparison:",
            code("fit-plain"),
            "**Good to know**\n\n" *
            "- `emit` takes one value per output. Use `no_update()` for an output that has not changed.\n" *
            "- Behind a proxy such as Nginx, check that it does not hold responses back until they are complete.\n" *
            "- Streaming is on by default. If you run several copies of your app behind a load balancer, see " *
            "`stream_multiplexed` on the [Upgrading](/upgrade) page."),
    ),
    html_section(className = "feature", [
        html_h2("Which kind of callback do I need?"),
        html_ul(className = "choices", [
            html_li([html_b("Ordinary"), "The answer is quick, or there is nothing to show until it is ready."]),
            html_li([html_b("Streaming"), "You have partial results worth showing. The work ends by itself after seconds."]),
            html_li([html_b("Background"), "The work takes long enough that people want a progress bar or a way out. ", dcc_link("See long jobs", href = "/jobs"), "."]),
            html_li([html_b("WebSocket"), "Julia and the page keep talking to each other, like the ", dcc_link("simulation on the home page", href = "/"), "."]),
        ]),
    ]),
)

function live_callbacks!(app)
    # [fit-stream]
    callback!(app, Output("fit-new", "figure"), Output("fit-new-note", "children"), Input("fit-run", "n_clicks");
              stream = true, prevent_initial_call = true) do emit, n
        y, p = measurement(n), FIRST_GUESS
        emit((fit_figure(y, p), "Starting from a rough guess"))
        for step in 1:FIT_STEPS
            p = improve(p, y)
            sleep(0.1)
            change = Patch()
            change["data"][2]["y"] = fit_curve(p)
            emit((change, @sprintf("Step %d of %d, typical error %.2f mm", step, FIT_STEPS, fit_error(p, y))))
        end
    end
    # [/fit-stream]

    # [fit-plain]
    callback!(app, Output("fit-old", "figure"), Output("fit-old-note", "children"), Input("fit-run", "n_clicks");
              prevent_initial_call = true,
              running = [(Output("fit-old-note", "children"), "Working. Nothing to see until it is done.", "")]) do n
        y, p = measurement(n), FIRST_GUESS
        for step in 1:FIT_STEPS
            p = improve(p, y)
            sleep(0.1)
        end
        return fit_figure(y, p), @sprintf("Done, typical error %.2f mm", fit_error(p, y))
    end
    # [/fit-plain]
end
