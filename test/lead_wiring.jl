# Standalone: julia -t 2 --project=. vendor/DashNext.jl/test/lead_wiring.jl (from DashApp)
using Test, Dash
using Dash: HTTP, JSON3

post_json(handler, path, body) = handler(HTTP.Request("POST", path,
    ["Content-Type" => "application/json"], JSON3.write(body)))

@testset "api_endpoint, manager keyword, grouped progress, set_props lock" begin
    app = dash()
    app.layout = html_div([dcc_input(id = "a", value = 1), html_div(id = "out")])
    callback!(app, Output("out", "children"), Input("a", "value"); api_endpoint = "double") do a
        2a
    end
    @test_throws ErrorException callback!("function(a){return a}", app,
        Output("out", "title"), Input("a", "value"); api_endpoint = "nope")
    @test_throws MethodError callback!(app, Output("out", "style"), Input("a", "value");
        not_a_keyword = 1) do a; a; end
    handler = make_handler(app)
    r = post_json(handler, "/double", [21])
    @test r.status == 200
    @test JSON3.read(String(r.body)) == 42

    manager = TaskBackgroundCallbackManager()
    app2 = dash(background_callback_manager = manager)
    @test get_background_manager(app2) === manager

    app3 = dash()
    app3.layout = html_div([dcc_input(id = "n", value = 2), html_div(id = "p"), html_div(id = "r")])
    callback!(app3; outputs = (result = Output("r", "children"),), inputs = (n = Input("n", "value"),),
              background = true, progress = Output("p", "children"), interval = 100) do set_progress, args
        set_progress("half")
        (result = args.n * 10,)
    end
    @test_throws ErrorException callback!(app3; outputs = Output("r", "title"),
        inputs = (n = Input("n", "value"),), background = true,
        progress = Output("p", "title")) do args
        args.n
    end
    @test length(app3.callbacks) == 1

    # set_props from many tasks into one context while it is drained concurrently.
    ctx = Dash.CallbackContext(HTTP.Response(200), Any[], Any[], Any[], String[])
    seen = Dict{String, Dict{String, Any}}()
    writers = [Threads.@spawn Dash.with_callback_context(ctx) do
        for i in 1:500
            set_props("c$t", (value = i,))
        end
    end for t in 1:4]
    while !all(istaskdone, writers)
        Dash._merge_props!(seen, Dash.take_updated_props!(ctx))
    end
    foreach(wait, writers)
    Dash._merge_props!(seen, Dash.take_updated_props!(ctx))
    @test sort(collect(keys(seen))) == ["c1", "c2", "c3", "c4"]
    @test all(seen["c$t"]["value"] == 500 for t in 1:4)
end
