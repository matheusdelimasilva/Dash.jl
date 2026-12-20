# Public-interface regression for callback context cleanup on a single Julia task.
# See KNOWN_ISSUES.md (#4). Uses only Dash's public API (`dash`, `callback!`,
# `make_handler`, `callback_context`, `PreventUpdate`) and isolates handler calls
# on dedicated tasks so leaked baseline state does not contaminate other tests.

@testset "callback context cleanup" begin
    seen_inside = String[]

    ctx_app = dash()
    ctx_app.layout = html_div([
        dcc_input(id = "ctx-in", value = ""),
        html_div(id = "ctx-out"),
    ])
    callback!(ctx_app, Output("ctx-out", "children"), Input("ctx-in", "value")) do val
        ctx = callback_context()
        push!(seen_inside, string(ctx.triggered[1].value))
        if startswith(string(val), "prevent")
            throw(PreventUpdate())
        elseif startswith(string(val), "error")
            error("intentional callback failure: $val")
        else
            return "ok:$(val):$(ctx.triggered[1].value)"
        end
    end

    handler = make_handler(ctx_app)

    function invoke_cb(val)
        body = JSON3.write((
            output = "ctx-out.children",
            outputs = (id = "ctx-out", property = "children"),
            inputs = [(id = "ctx-in", property = "value", value = val)],
            state = Any[],
            changedPropIds = ["ctx-in.value"],
        ))
        req = HTTP.Request("POST", "/_dash-update-component",
                           ["Content-Type" => "application/json"], body)
        return handler(req)
    end

    function context_inaccessible()
        try
            callback_context()
            return false
        catch err
            err isa ErrorException || err isa ArgumentError || rethrow()
            return true
        end
    end

    # Keep every request in a sequence on one isolated task. Check cleanup
    # immediately, before the next invocation can change the context.
    function sequence(values)
        fetch(@async begin
            before = context_inaccessible()
            results = map(values) do value
                r = invoke_cb(value)
                clean = context_inaccessible()
                output = r.status == 200 ? resp(JSON3.read(r.body)[:response], "ctx-out", "children") : nothing
                (; status = r.status, output, clean)
            end
            (; before, results)
        end)
    end

    control = sequence(["clean"])
    @test control.before
    @test only(control.results).status == 200
    @test only(control.results).output == "ok:clean:clean"
    @test only(control.results).clean

    empty!(seen_inside)
    values = ["prevent-1", "prevent-2", "prevent-3", "error-1", "error-2", "error-3", "after-errors"]
    run = sequence(values)
    @test run.before
    @test [r.status for r in run.results[1:3]] == [204, 204, 204]
    @test [r.status for r in run.results[4:6]] == [500, 500, 500]
    @test last(run.results).status == 200
    @test last(run.results).output == "ok:after-errors:after-errors"
    @test seen_inside == values
    @test context_inaccessible()

    known_issue("callback_context() is cleared after every callback on a reused task") do
        all(r -> r.clean, run.results)
    end
end
