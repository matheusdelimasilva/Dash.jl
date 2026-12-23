# Pages: one registered page that serves eight planets, link previews and old addresses.

const PLANETS = [
    (id = "mercury", name = "Mercury", km = 4_879, year = 88.0, gravity = 3.7),
    (id = "venus", name = "Venus", km = 12_104, year = 224.7, gravity = 8.9),
    (id = "earth", name = "Earth", km = 12_756, year = 365.2, gravity = 9.8),
    (id = "mars", name = "Mars", km = 6_792, year = 687.0, gravity = 3.7),
    (id = "jupiter", name = "Jupiter", km = 142_984, year = 4_331.0, gravity = 23.1),
    (id = "saturn", name = "Saturn", km = 120_536, year = 10_747.0, gravity = 9.0),
    (id = "uranus", name = "Uranus", km = 51_118, year = 30_589.0, gravity = 8.7),
    (id = "neptune", name = "Neptune", km = 49_528, year = 59_800.0, gravity = 11.0),
]
planet(id) = something(findfirst(p -> p.id == id, PLANETS), 0) |> i -> i == 0 ? nothing : PLANETS[i]
planet_name(id) = isnothing(planet(id)) ? "Unknown planet" : planet(id).name
commas(n) = replace(string(round(Int, n)), r"(?<=\d)(?=(\d{3})+$)" => ",")

pages_layout(; _...) = page(
    "Build apps with many pages",
    "This whole app is built with the new page system: every item in the menu is a registered page.",
    feature(
        "One page, eight addresses",
        "All eight planets are the same page. The planet and the units are part of the address, so you can bookmark or share exactly what you see.",
        html_ul(className = "planets", [
            html_li(dcc_link(href = "/pages/planet/$(p.id)", [
                html_span(className = "planet-dot", style = (width = "$(d)px", height = "$(d)px")), html_span(p.name)]))
            for p in PLANETS for d in (round(Int, 8 + 38 * (p.km / 142_984)^0.6),)
        ]);
        then = "You placed a `dcc_location`, wrote a callback that compared addresses, and built the pages yourself.",
        now = "Register each page with its address. Parts in angle brackets arrive as arguments.",
        how = how("pages",
            "Create the app with `use_pages = true` and register each page. In `/pages/planet/<id>`, the `id` part is passed to your layout " *
            "function, and so is anything after `?` in the address, such as `units`.",
            code("planet-page"),
            "The layout is an ordinary function with keyword arguments:",
            code("planet-layout"),
            "**Good to know**\n\n" *
            "- Put `page_container()` in `app.layout` where the current page should appear.\n" *
            "- `page_registry(app)` lists all pages. The menu of this app is a loop over it.\n" *
            "- Your own router still works. You do not have to move to pages.\n" *
            "- Pages are registered in code. Unlike Python Dash, there is no automatic `pages/` folder."),
    ),
    feature(
        "Links that introduce themselves",
        "Paste a link into Slack or Teams and it shows a card with a title and description. " *
        "This card is read from the page's real HTML, the same way those tools do it.",
        dcc_radioitems(id = "preview-path", inline = true, className = "segments", value = "/pages/planet/saturn",
                       options = [(label = "Saturn", value = "/pages/planet/saturn"), (label = "Long jobs", value = "/jobs"), (label = "Home", value = "/")]),
        html_div(id = "preview-card", className = "preview", role = "status");
        then = "Every address of your app had the same title and no description.",
        now = "Each page has its own title and description, which can depend on the address.",
        how = how("preview",
            "Pass `title`, `description` and optionally `image` to `register_page!`, or to `dash(...)` as the default for the whole app. " *
            "Either can be a function of the address, as in the planet page above. Dash writes the tags that link previews and search engines read."),
    ),
    feature(
        "Old links keep working",
        "Pages move. Give a page the addresses it used to have, and visitors land in the right place.",
        html_p([html_a("Open /planets, an address this page used to have", href = "/planets", target = "_blank"), " or ",
                html_a("an address that never existed", href = "/no-such-page", target = "_blank"), "."]);
        then = "What an old address showed was up to the router you wrote.",
        now = "`redirect_from` forwards old addresses, and you can register your own “not found” page.",
        how = how("redirects",
            "List the old addresses when you register the page. A page with `not_found_404 = true` is shown for everything else.",
            code("redirects")),
    ),
)

# [planet-layout]
function planet_layout(; id, units = "km", _...)
    p = planet(id)
    isnothing(p) && return not_found_layout()
    miles = units == "mi"
    size = miles ? "$(commas(p.km * 0.621371)) mi" : "$(commas(p.km)) km"
    return page(
        p.name, "$(p.name) is $(round(p.km / 12_756; digits = 1)) times as wide as Earth.",
        html_dl(className = "facts", [
            html_div([html_dt("Diameter"), html_dd(size)]),
            html_div([html_dt("Length of a year"), html_dd("$(commas(p.year)) Earth days")]),
            html_div([html_dt("Gravity"), html_dd("$(p.gravity) m/s²")]),
        ]),
        html_p(dcc_link(miles ? "Show kilometres" : "Show miles", href = "/pages/planet/$id?units=$(miles ? "km" : "mi")")),
        html_p(dcc_link("Back to pages", href = "/pages")),
    )
end
# [/planet-layout]

not_found_layout(; _...) = page("There is no page here", "This is the app's own “not found” page.",
                                html_p(dcc_link("Go to the overview", href = "/")))

function pages_callbacks!(app)
    callback!(ClientsideFunction("showcase", "preview"), app, Output("preview-card", "children"), Input("preview-path", "value"))
end
