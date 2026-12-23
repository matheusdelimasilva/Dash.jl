# Upgrading: what keeps working, what to check, and the smaller additions.

# [old-figure]
old_figure() = (
    data = [(type = "bar", x = ["Mon", "Tue", "Wed", "Thu", "Fri"], y = [12, 19, 15, 22, 17], marker = (color = GREEN,))],
    layout = (title = "Parts tested per day", titlefont = (size = 20,), yaxis = (title = "Parts",)),
)
# [/old-figure]

const CHECKS = [
    ("Range sliders with pushable", "`pushable = 10` now means 10 steps, not 10 units.", "Divide the old number by the slider's `step`."),
    ("Custom React components", "Dash no longer sends the `loading_state` prop, and runs React 18.", "Guard any code that reads `loading_state`, then rebuild."),
    ("Proxy or firewall rules", "The address `/_dash-update-component` now has `?endId=…` after it.", "Allow a query string on that address."),
    ("Several servers behind a load balancer", "Streaming expects a visitor to stay on the same server.",
     "Use sticky sessions and the same `DASH_SECRET_KEY` everywhere, or `dash(stream_multiplexed = false)`."),
]

const EXTRAS = [
    ("Notebooks", "Return `app` from a Jupyter or Pluto cell and it runs right there."),
    ("Large inputs", "`compress_payload = true` compresses what the browser sends to a callback."),
    ("Tidier developer tools", "`hidden = true` leaves a callback out of the callback graph."),
    ("Callbacks written in JavaScript", "They can use `Patch` and `set_props` too, and see which input changed."),
    ("Optional inputs", "`allow_optional = true` lets a callback refer to a component that is not on the page."),
    ("Correct file types", "SVG images, fonts and WebAssembly in your `assets` folder are served correctly."),
    ("NaN and Inf", "They reach charts as gaps, instead of making the callback fail."),
    ("Money in tables", "`TableFormat.money` no longer throws an error."),
]

upgrade_layout(; _...) = page(
    "Upgrade an existing app",
    "Code written for 1.5 should run without changes. This is what to expect.",
    feature(
        "Your old charts still work",
        "This chart is written the 1.5 way, with a plain text title. The new Plotly.js no longer accepts that, so Dash.jl translates it on the way to the browser.",
        chart("old-chart", old_figure(); height = 340);
        then = "Plotly.js 2, with text titles and Mapbox maps.",
        now = "Plotly.js 4. Old titles and Mapbox maps are converted for you, and your Julia objects are left alone.",
        how = how("old-figure", "There is nothing to do. This is the code of the chart above, as you would have written it for 1.5:", code("old-figure"),
                  "In new code, write `title = (text = \"Parts tested per day\",)` and use `scattermap` in place of `scattermapbox`.";
                  label = "See the code"),
    ),
    html_section(className = "feature", [
        html_h2("Install it"),
        html_p(rich("It is a drop-in replacement: same package name, same `using Dash`. Bootstrap components keep working too.")),
        how("install",
            "This version is installed from its repository, not from the Julia registry:",
            code_text("using Pkg\nPkg.add(url = \"https://github.com/matheusdelimasilva/Dash.jl\")"; id = "install"),
            "To go back, run `Pkg.free(\"Dash\")`.\n\nThe repository has a full guide, `TRANSITION_MANUAL.md`, with examples of everything in this app.";
            label = "How to install"),
    ]),
    html_section(className = "feature", [
        html_h2("Four things to check"),
        html_ul(className = "checks", [html_li([html_h3(what), dcc_markdown(change), dcc_markdown("**Do this:** $fix")]) for (what, change, fix) in CHECKS]),
    ]),
    html_section(className = "feature", [
        html_h2("Smaller things that got better"),
        html_ul(className = "extras", [html_li([html_h3(name), dcc_markdown(text)]) for (name, text) in EXTRAS]),
    ]),
)
