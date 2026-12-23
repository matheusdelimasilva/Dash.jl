using Dash
using Dash.Contexts
using Test
@testset "callback request and side effects" begin
    request = Dash.HTTP.Request("POST", "/_dash-update-component?view=all",
                                ["Cookie" => "mode=dark", "Origin" => "http://localhost"])
    changed = raw"""{"n":2,"type":"a.b"}.value"""
    item = (id = (type = "a.b", n = 2), property = "value", value = false)
    ctx = Dash.CallbackContext(Dash.HTTP.Response(200), [], [[item]], [],
                               [changed, "button.n_clicks"]; request = request)
    Dash.with_callback_context(ctx) do
        @test callback_context().triggered_id == (n = 2, type = "a.b")
        @test ctx.triggered_prop_ids["button.n_clicks"] == "button"
        @test first(ctx.triggered).value === false
        @test ctx.cookies["mode"] == "dark" && ctx.args["view"] == "all"
        @test ctx.origin == "http://localhost" && ctx.remote === nothing
        set_props(item.id, (value = 1, disabled = true))
        set_props(Dict("n" => 2, "type" => "a.b"), Dict("value" => 3))
        @test only(values(ctx.updated_props)) == Dict{String, Any}("value" => 3, "disabled" => true)
    end
    @test_throws ErrorException set_props("button", (disabled = true,))
end
@testset "task context" begin
    storage = TaskContextStorage()
    @test !has_context(storage)
    with_context(storage, "test") do
        @test has_context(storage)
        @test get_context(storage) == "test"
        with_context(storage, "inner") do
            @test has_context(storage)
            @test get_context(storage) == "inner"
        end
        @test get_context(storage) == "test"
    end
    @test !has_context(storage)
end
@testset "multiple tasks context" begin
    storage = TaskContextStorage()
    @test !has_context(storage)
    with_context(storage, "test") do
        @test has_context(storage)
        @test get_context(storage) == "test"
        @sync begin
            @async begin
                # Started inside `with_context`, so it inherits the value.
                @test get_context(storage) == "test"
            end
            @async begin
                with_context(storage, "async_1") do
                    sleep(0.1)
                    @test get_context(storage) == "async_1"
                end
            end
            @async begin
                with_context(storage, "async_2") do
                    @test get_context(storage) == "async_2"
                end
            end
        end
        @test get_context(storage) == "test"

    end
    @test !has_context(storage)
end
@testset "spawned tasks inherit the context" begin
    storage = TaskContextStorage()
    release = Channel{Nothing}(1)
    unrelated = Threads.@spawn (take!(release); has_context(storage))
    late = with_context(storage, "outer") do
        @test fetch(Threads.@spawn get_context(storage)) == "outer"
        @test fetch(@async fetch(Threads.@spawn get_context(storage))) == "outer"
        # An override in a child task stays in that child.
        @test fetch(Threads.@spawn with_context(() -> get_context(storage), storage, "child")) == "child"
        @test get_context(storage) == "outer"
        # A task that already existed does not see the value.
        put!(release, nothing)
        @test !fetch(unrelated)
        # A custom logger does not hide the context.
        @test Base.CoreLogging.with_logger(() -> get_context(storage), Base.CoreLogging.NullLogger()) == "outer"
        Threads.@spawn (take!(release); get_context(storage))
    end
    @test !has_context(storage)
    @test_throws ArgumentError get_context(storage)
    put!(release, nothing)
    @test fetch(late) == "outer"
    @test_throws ErrorException with_context(() -> error("failure"), storage, "failing")
    @test !has_context(storage)
end
@testset "callback context in spawned tasks" begin
    app = dash()
    app.layout = html_div([dcc_input(id = "mode"), html_div(id = "out"), html_div(id = "status")])
    callback!(app, Output("out", "children"), Input("mode", "value")) do mode
        if mode == "spawn"
            wait(Threads.@spawn set_props("status", (children = "spawn",)))
        elseif mode == "async"
            wait(@async set_props("status", (children = "async",)))
        elseif mode == "threads"
            Threads.@threads for i in 1:20
                set_props("status-$i", (children = i,))
            end
        end
        return fetch(Threads.@spawn callback_context().triggered_id)
    end
    handler = make_handler(app)
    function call(mode)
        body = Dash.JSON3.write((
            output = "out.children", outputs = (id = "out", property = "children"),
            inputs = [(id = "mode", property = "value", value = mode)], state = [],
            changedPropIds = ["mode.value"],
        ))
        response = handler(Dash.HTTP.Request("POST", "/_dash-update-component",
                                             ["Content-Type" => "application/json"], body))
        @test response.status == 200
        return Dash.JSON3.read(response.body)
    end
    for mode in ("spawn", "async")
        result = call(mode)
        @test result.sideUpdate.status.children == mode
        @test result.response.out.children == "mode"
    end
    @test length(call("threads").sideUpdate) == 20
    # Concurrent callbacks, each with its own tasks, don't mix their updates.
    modes = repeat(["spawn", "async"], 20)
    results = map(fetch, [Threads.@spawn call(mode) for mode in modes])
    @test [r.sideUpdate.status.children for r in results] == modes
end
@testset "websocket context in spawned tasks" begin
    ws = Dash.DashWebsocketCallback("renderer", Channel{String}(1), Dict{String, Channel{Any}}(),
                                    ReentrantLock(), Threads.Atomic{Bool}(false))
    @test Dash.with_websocket_context(() -> fetch(Threads.@spawn websocket_context()), ws) === ws
    @test websocket_context() === nothing
end
