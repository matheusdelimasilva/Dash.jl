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
                @test !has_context(storage)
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
