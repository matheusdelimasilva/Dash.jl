# Long jobs: a heavy calculation in the background, while a timer checks that the app still answers.

const GAP_BINS = range(-0.6, 1.0, length = 65)

"Assemble `n` sets of four parts at random. Counts the gap that is left, and the sets that do not fit."
function assemble!(counts, rng, n, tolerance)
    sigma, misfits = tolerance / 3, 0
    for _ in 1:n
        gap = 0.2 + sigma * (randn(rng) + randn(rng) + randn(rng) + randn(rng))
        misfits += gap < 0
        bin = floor(Int, (gap + 0.6) / step(GAP_BINS)) + 1
        1 <= bin <= length(counts) && (counts[bin] += 1)
    end
    return misfits
end

function gap_figure(counts)
    centres = round.(GAP_BINS[1:end-1] .+ step(GAP_BINS) / 2; digits = 4)
    share = sum(counts) == 0 ? counts : round.(100 .* counts ./ sum(counts); digits = 3)
    return (
        data = [(type = "bar", x = centres, y = share, marker = (color = [c < 0 ? PURPLE : GREEN for c in centres],),
                 hovertemplate = "Gap %{x:.2f} mm: %{y:.2f}% of assemblies<extra></extra>")],
        layout = chart_layout(xtitle = "Gap left in the housing (mm)", ytitle = "Share of assemblies (%)", bargap = 0.12,
                              xaxis = (range = [-0.6, 1.0],),
                              annotations = [(x = -0.3, y = 1, yref = "paper", text = "Does not fit", showarrow = false),
                                             (x = 0.6, y = 1, yref = "paper", text = "Fits", showarrow = false)]),
    )
end

const FIRST_LOOK = zeros(Int, length(GAP_BINS) - 1)
assemble!(FIRST_LOOK, Xoshiro(2), 1_000_000, 0.2)

beat_figure() = (
    data = [(type = "bar", x = Int[], y = Float64[], marker = (color = GREEN,),
             hovertemplate = "Answered in %{y:.0f} ms<extra></extra>")],
    layout = chart_layout(xtitle = "Click number", ytitle = "Answer time (ms)", yaxis = (rangemode = "tozero",), bargap = 0.3,
                          margin = (l = 56, r = 8, t = 8, b = 44)),
)

jobs_layout(; _...) = page(
    "Run long jobs without freezing the app",
    "Start something heavy, watch its progress, change your mind, and keep using the rest of the app in the meantime.",
    feature(
        "Will the parts fit?",
        "Four parts go into a housing that leaves 0.2 mm to spare. Each part varies a little. Julia builds 500 million " *
        "assemblies at random and counts how many do not fit. That keeps a processor core busy for several seconds.",
        html_div(className = "controls", [
            field("How much each part may vary (± mm)",
                  dcc_slider(id = "tolerance", min = 0.05, max = 0.4, step = 0.05, value = 0.2,
                             marks = Dict("0.05" => "0.05", "0.2" => "0.20", "0.4" => "0.40"))),
            button("Build 500 million", "job-run"),
            button("Cancel", "job-cancel"; kind = "quiet", disabled = true),
        ]),
        html_div(html_div(id = "job-bar", style = (width = "0%",)), className = "bar"),
        html_p("Ready.", id = "job-note", className = "note", role = "status"),
        html_div(className = "versus wide-left", [
            html_div([html_h3("A quick look at 1 million assemblies", id = "job-title"), chart("job-chart", gap_figure(FIRST_LOOK); height = 290)]),
            html_div([html_h3("Is the app still answering?"),
                      html_p("While the job runs, this page clicks a small callback twice a second and times the answer.", id = "beat-note", className = "note"),
                      chart("beat-chart", beat_figure(); height = 230)]),
        ]),
        dcc_interval(id = "beat", interval = 500, disabled = true),
        html_span(id = "beat-echo", hidden = true),
        dcc_store(id = "beat-time"),
        Threads.nthreads() > 1 ? nothing : html_p(className = "warning",
            "Julia was started with one thread, so the clicks will be slow here. Restart with julia -t auto.");
        then = "A heavy callback blocked everything. We measured it: with a callback busy for 3 seconds, a click that " *
               "normally takes under 1 ms waited 2.5 seconds, even with four threads.",
        now = "`background = true` moves the work aside. Progress, Cancel and remembered answers are options on the same callback.",
        how = how("jobs",
            "Set `background = true` on an ordinary callback. The other options are independent, so use the ones you need:\n\n" *
            "- `progress`: outputs you can update while working. Your function receives `set_progress` as its first argument.\n" *
            "- `cancel`: the input that stops the job.\n" *
            "- `running`: what to change on the page while the job runs, and what to change it back to.\n" *
            "- `cache = true`: the same arguments return the stored answer. The number of clicks is an argument too, so leave it out with `cache_args_to_ignore`.",
            code("job"),
            "**Good to know**\n\n" *
            "- Start Julia with several threads: `julia -t auto`.\n" *
            "- Cancel frees the page at once and throws the result away. Julia cannot kill a task halfway, so the calculation " *
            "itself runs to its end unless your code checks a flag of its own.\n" *
            "- Jobs and stored answers live in the server's memory and disappear when it restarts. By default it keeps the last 128 answers.\n" *
            "- Do the work in short pieces, as this one does. Julia sometimes has to pause all threads to free memory, and it waits for a tight loop to finish first.\n" *
            "- Threads also help callbacks you don't change: each one now runs on its own thread."),
    ),
)

function jobs_callbacks!(app)
    # [job]
    callback!(app,
        Output("job-chart", "figure"), Output("job-title", "children"), Output("job-note", "children"),
        Input("job-run", "n_clicks"), State("tolerance", "value");
        prevent_initial_call = true,
        background = true,
        interval = 250,                                      # how often the page asks for news, in ms
        progress = [Output("job-bar", "style"), Output("job-note", "children")],
        cancel = [Input("job-cancel", "n_clicks")],
        running = [
            (Output("job-run", "disabled"), true, false),
            (Output("job-cancel", "disabled"), false, true),
            (Output("beat", "disabled"), false, true),
        ],
        cache = true,
        cache_args_to_ignore = [1],                          # the click count is not part of the question
    ) do set_progress, _, tolerance
        started, rng = time(), Xoshiro(1)
        counts, misfits, rounds = zeros(Int, length(GAP_BINS) - 1), 0, 500
        for i in 1:rounds
            misfits += assemble!(counts, rng, 1_000_000, tolerance)
            set_progress(((width = "$(i / 5)%",), "$(i) million of 500 million built"))
        end
        percent = @sprintf("%.2f%%", 100misfits / 500_000_000)
        note = @sprintf("Computed at %s in %.1f seconds. Run it again to get this stored answer at once, or move the slider for a new one.", Dates.format(now(), "HH:MM:SS"), time() - started)
        return gap_figure(counts), "$percent of assemblies do not fit", note
    end
    # [/job]

    callback!(app, Output("job-bar", "style"; allow_duplicate = true), Output("job-note", "children"; allow_duplicate = true),
              Input("job-cancel", "n_clicks"); prevent_initial_call = true) do _
        return (width = "0%",), "Cancelled. The result, if any, will be ignored."
    end

    callback!(n -> n, app, Output("beat-echo", "children"), Input("beat", "n_intervals"); prevent_initial_call = true)
    callback!("(t, n) => [{x: [[n]], y: [[t.ms]]}, [0], 40]", app, Output("beat-chart", "extendData"),
              Input("beat-time", "data"), State("beat", "n_intervals"); prevent_initial_call = true)
    callback!("""t => `Last answer took \${Math.max(1, Math.round(t.ms))} ms, while the job was running.`""", app,
              Output("beat-note", "children"), Input("beat-time", "data"); prevent_initial_call = true)
end
