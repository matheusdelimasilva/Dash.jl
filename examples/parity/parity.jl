# Run from the fork root: julia --project=examples/parity examples/parity/parity.jl
# (PORT sets the port, default 8052.) Instantiate once with
# julia --project=examples/parity -e 'using Pkg; Pkg.instantiate()'
using Dash

function reading_list()
    books = ["The Time Machine", "Persuasion", "The Secret Garden"]
    html_main(style = (maxWidth = "42rem", margin = "8vh auto", padding = "1rem",
                       fontFamily = "system-ui", color = "#193835")) do
        html_h1("Reading list"),
        html_p("Choose a book to add to your list. Clear your selection to try the error handler."),
        dcc_dropdown(id = "book", value = first(books), closeOnSelect = true,
                     options = [(label = html_span(book), value = book) for book in books]),
        html_div(style = (display = "flex", gap = ".5rem", margin = "1rem 0")) do
            html_button("Add book", id = "add", n_clicks = 0),
            html_button("Clear list", id = "clear", n_clicks = 0),
            html_button("Count books", id = "count", n_clicks = 0),
            html_button("Add a note locally", id = "note", n_clicks = 0)
        end,
        html_p(id = "status", role = "status"),
        dcc_loading(html_ol(Any[], id = "books"), delay_show = 150),
        html_ul(Any[], id = "notes"),
        dcc_link("View a sample review", href = "/review/42?edition=first")
    end
end

function parity_app()
    app = dash(use_pages = true, include_assets_files = false)
    register_page!(app, "/"; title = "Reading list", layout = reading_list)
    register_page!(app, "/review/<id>"; title = "Book review", description = "A reader's notes",
                   layout = (; id, edition = "standard") -> html_main([
                       html_h1("Review $id"), html_p("Edition: $edition"),
                       dcc_link("Back to list", href = "/")]))

    callback!(app, Output("books", "children"), Input("add", "n_clicks"), State("book", "value");
              prevent_initial_call = true, running = [(Output("add", "disabled"), true, false)],
              on_error = err -> set_props("status", (children = "Choose a book first.",))) do _, book
        isnothing(book) && throw(ArgumentError("Missing book"))
        patch = Patch()
        push!(patch, html_li(book))
        set_props("status", (children = "Added $book.",))
        return patch
    end

    callback!(app, Output("books", "children"; allow_duplicate = true), Input("clear", "n_clicks");
              prevent_initial_call = true) do _
        set_props("status", (children = "List cleared.",))
        return Any[]
    end

    callback!(app, Input("count", "n_clicks"), State("books", "children");
              prevent_initial_call = true) do _, books
        set_props("status", (children = "Book count: $(length(books))",))
    end

    callback!("""function(n) {
        const id = dash_clientside.callback_context.triggered_id;
        dash_clientside.set_props("status", {children: "Added " + id + " " + n});
        return new dash_clientside.Patch().append([], "Reading note " + n).build();
    }""", app, Output("notes", "children"), Input("note", "n_clicks"); prevent_initial_call = true)
    return app
end

if abspath(PROGRAM_FILE) == @__FILE__
    run_server(parity_app(), "127.0.0.1", parse(Int, get(ENV, "PORT", "8052")))
end
