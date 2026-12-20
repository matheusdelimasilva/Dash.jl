using Test
using Dash
import Dash: HTTP, JSON3, SHA

function _post_callback(handler, payload; headers = Pair{String, String}[], target = "/_dash-update-component")
    body = Vector{UInt8}(JSON3.write(payload))
    req = HTTP.Request("POST", target, headers, body)
    return Dash.HttpHelpers.handle(handler, req)
end

function _get_dependencies(handler)
    req = HTTP.Request("GET", "/_dash-dependencies")
    resp = Dash.HttpHelpers.handle(handler, req)
    @test resp.status == 200
    return JSON3.read(String(resp.body))
end

@testset "Modern Dash 4.5.2 Callbacks" begin

    @testset "Legacy positional constructors & compatibility" begin
        o = Output("a", "children")
        i = Input("b", "value")
        s = State("c", "data")
        @test o.id == "a" && o.property == "children"
        @test !o.allow_duplicate && !o.partial_pattern
        @test !i.allow_optional && !i.partial_pattern
        @test !s.allow_optional && !s.partial_pattern

        deps = Dash.CallbackDeps(o, i, s)
        cb = Dash.Callback((x, y) -> x, deps, false)
        @test cb.prevent_initial_call == false
        @test isnothing(cb.running)
        @test isnothing(cb.on_error)

        # Legacy exact response format (no sideUpdate key when set_props unused)
        app = dash()
        app.layout = html_div() do
            dcc_input(id = "my-id", value = "init", type = "text"),
            html_div(id = "my-div")
        end
        callback!(app, Output("my-div", "children"), Input("my-id", "value")) do v
            return v
        end
        handler = make_handler(app)
        resp = _post_callback(handler, (
            output = "my-div.children",
            changedPropIds = ["my-id.value"],
            inputs = [(id = "my-id", property = "value", value = "hello")]
        ))
        @test resp.status == 200
        @test String(resp.body) == """{"response":{"my-div":{"children":"hello"}},"multi":true}"""

        # Zero ambiguities introduced in callback!
        @test isempty(Test.detect_ambiguities(Dash))
    end

    @testset "allow_duplicate, disambiguation, duplicate protection, initial guard" begin
        # Initial guard: allow_duplicate requires prevent_initial_call=true or "initial_duplicate"
        app = dash()
        app.layout = html_div() do
            dcc_input(id = "in1", value = "a"),
            dcc_input(id = "in2", value = "b"),
            html_div(id = "out"),
            html_div(id = "out2")
        end
        @test_throws ErrorException callback!(
            app, Output("out", "children"; allow_duplicate = true), Input("in1", "value")
        ) do v
            v
        end
        @test_throws ErrorException callback!(
            app, Output("out", "children"; allow_duplicate = true), Input("in1", "value");
            prevent_initial_call = false
        ) do v
            v
        end

        # Primary output + duplicate output with prevent_initial_call=true
        callback!(app, Output("out", "children"), Input("in1", "value")) do v
            "primary:$v"
        end
        callback!(
            app, Output("out", "children"; allow_duplicate = true), Input("in2", "value");
            prevent_initial_call = true
        ) do v
            "dup:$v"
        end
        # Second duplicate output with different inputs and "initial_duplicate"
        callback!(
            app, Output("out", "children"; allow_duplicate = true), Input("in1", "value"), Input("in2", "value");
            prevent_initial_call = "initial_duplicate"
        ) do v1, v2
            "both:$v1:$v2"
        end

        # Stable deterministic SHA-256 disambiguation
        hash_in2 = bytes2hex(SHA.sha256("in2.value"))
        hash_both = bytes2hex(SHA.sha256("in1.value.in2.value"))
        dup_key_in2 = "out.children@$(hash_in2)"
        dup_key_both = "out.children@$(hash_both)"
        @test haskey(app.callbacks, Symbol("out.children"))
        @test haskey(app.callbacks, Symbol(dup_key_in2))
        @test haskey(app.callbacks, Symbol(dup_key_both))
        @test app.callbacks[Symbol(dup_key_in2)].prevent_initial_call == true
        @test app.callbacks[Symbol(dup_key_both)].prevent_initial_call == false

        # Symbol :initial_duplicate also works
        app_sym = dash()
        app_sym.layout = html_div([dcc_input(id = "in1"), html_div(id = "out")])
        callback!(
            app_sym, Output("out", "children"; allow_duplicate = true), Input("in1", "value");
            prevent_initial_call = :initial_duplicate
        ) do v
            v
        end
        @test app_sym.callbacks[Symbol("out.children@$(bytes2hex(SHA.sha256("in1.value")))")].prevent_initial_call == false

        # App-level prevent_initial_callbacks=true satisfies initial guard
        app_pic = dash(prevent_initial_callbacks = true)
        app_pic.layout = html_div([dcc_input(id = "in1"), html_div(id = "out")])
        callback!(app_pic, Output("out", "children"; allow_duplicate = true), Input("in1", "value")) do v
            v
        end
        @test length(app_pic.callbacks) == 1
        @test first(values(app_pic.callbacks)).prevent_initial_call == true

        # Runtime dispatch strips @hash from property name
        handler = make_handler(app)
        resp = _post_callback(handler, (
            output = dup_key_in2,
            outputs = (id = "out", property = "children@$(hash_in2)"),
            changedPropIds = ["in2.value"],
            inputs = [(id = "in2", property = "value", value = "world")]
        ))
        @test resp.status == 200
        body = JSON3.read(String(resp.body))
        @test body.response.out.children == "dup:world"

        # Duplicate protection:
        # 1. Ordinary duplicate single output (legacy error message preserved)
        err = @test_throws ErrorException callback!(app, Output("out", "children"), Input("in2", "value")) do v
            v
        end
        @test err.value.msg == "Multiple callbacks can not target the same output. Offending output: out.children"

        # 2. Non-duplicate output inside multi-output colliding with existing single output
        @test_throws ErrorException callback!(
            app, [Output("out", "children"), Output("out2", "children")], Input("in2", "value")
        ) do v
            (v, v)
        end

        # 3. Duplicate outputs within the same callback
        @test_throws ErrorException callback!(
            app, [Output("out2", "children"), Output("out2", "children")], Input("in1", "value")
        ) do v
            (v, v)
        end

        # 4. Two allow_duplicate=true outputs with identical inputs collide
        @test_throws ErrorException callback!(
            app, Output("out", "children"; allow_duplicate = true), Input("in2", "value");
            prevent_initial_call = true
        ) do v
            v
        end

        # 5. Multi-output mixing allow_duplicate=true and allow_duplicate=false
        app_mix = dash()
        app_mix.layout = html_div([dcc_input(id = "a"), dcc_input(id = "b"), html_div(id = "x"), html_div(id = "y")])
        callback!(app_mix, Output("x", "children"), Input("a", "value")) do v
            v
        end
        callback!(
            app_mix,
            [Output("x", "children"; allow_duplicate = true), Output("y", "children")],
            Input("b", "value");
            prevent_initial_call = true
        ) do v
            ("dx:$v", "y:$v")
        end
        hb = bytes2hex(SHA.sha256("b.value"))
        expected_mix_id = "..x.children@$(hb)...y.children.."
        @test haskey(app_mix.callbacks, Symbol(expected_mix_id))

        # 6. Duplicate figure output still runs modernize_figure after stripping @hash
        app_fig = dash(prevent_initial_callbacks = true)
        app_fig.layout = html_div([dcc_input(id = "in1"), dcc_graph(id = "g")])
        callback!(app_fig, Output("g", "figure"; allow_duplicate = true), Input("in1", "value")) do v
            Dict(:data => [], :layout => Dict(:title => v))
        end
        h_fig = make_handler(app_fig)
        fig_hash = bytes2hex(SHA.sha256("in1.value"))
        resp_fig = _post_callback(h_fig, (
            output = "g.figure@$(fig_hash)",
            outputs = (id = "g", property = "figure@$(fig_hash)"),
            changedPropIds = ["in1.value"],
            inputs = [(id = "in1", property = "value", value = "My Title")]
        ))
        @test resp_fig.status == 200
        fig_body = JSON3.read(String(resp_fig.body))
        @test haskey(fig_body.response.g, :figure)
        @test fig_body.response.g.figure.layout.title.text == "My Title"

        # 7. Clientside string callback with allow_duplicate gets distinct function names
        app_cs = dash(prevent_initial_callbacks = true)
        app_cs.layout = html_div([dcc_input(id = "in1"), dcc_input(id = "in2"), html_div(id = "out")])
        callback!("function(x){return x;}", app_cs, Output("out", "children"; allow_duplicate = true), Input("in1", "value"))
        callback!("function(x){return x;}", app_cs, Output("out", "children"; allow_duplicate = true), Input("in2", "value"))
        fnames = [cb.func.function_name for cb in values(app_cs.callbacks)]
        @test length(unique(fnames)) == 2
    end

    @testset "allow_optional and partial_pattern" begin
        # Partial pattern matching equality rules (per vendor/dash test_partial_matching.py)
        @test Input((type = "btn",), "n_clicks"; partial_pattern = true) == Input((type = "btn", index = 1), "n_clicks")
        @test Input((type = "btn",), "n_clicks"; partial_pattern = true) != Input((type = "link", index = 1), "n_clicks")
        @test Input((type = MATCH,), "n_clicks"; partial_pattern = true) == Input((type = "btn", index = 1), "n_clicks")
        @test Input((type = ALL,), "n_clicks"; partial_pattern = true) == Input((type = "btn", index = 1, page = "home"), "n_clicks")
        @test Input((category = "nav",), "n_clicks"; partial_pattern = true) != Input((type = "btn", index = 1), "n_clicks")
        @test Input((type = "btn",), "n_clicks") != Input((type = "btn", index = 1), "n_clicks")
        @test Input((type = "btn", index = 1), "n_clicks") == Input((type = "btn",), "n_clicks"; partial_pattern = true)
        @test Output((type = "disp",), "children"; partial_pattern = true) == Output((type = "disp", index = 1), "children")
        @test State((type = "st",), "data"; partial_pattern = true) == State((type = "st", page = "p"), "data")

        # Serialization in /_dash-dependencies
        app = dash()
        app.layout = html_div([
            dcc_input(id = "req", value = "x"),
            html_div(id = (type = "disp", index = 1))
        ])
        callback!(
            app,
            Output((type = "disp",), "children"; partial_pattern = true),
            Input("req", "value"),
            Input("opt-in", "value"; allow_optional = true),
            Input((type = "btn",), "n_clicks"; partial_pattern = true),
            State("opt-state", "data"; allow_optional = true, partial_pattern = false),
            State((type = "meta",), "data"; allow_optional = true, partial_pattern = true)
        ) do req, opt_in, btn_clicks, opt_state, meta
            return ["$req|$(opt_in)|$(btn_clicks)|$(opt_state)|$(meta)"]
        end

        handler = make_handler(app)
        deps = _get_dependencies(handler)
        @test length(deps) == 1
        cb = deps[1]

        @test !haskey(cb.inputs[1], :allow_optional)
        @test !haskey(cb.inputs[1], :partial)

        @test cb.inputs[2].allow_optional == true
        @test !haskey(cb.inputs[2], :partial)

        @test !haskey(cb.inputs[3], :allow_optional)
        @test cb.inputs[3].partial == true

        @test cb.state[1].allow_optional == true
        @test !haskey(cb.state[1], :partial)

        @test cb.state[2].allow_optional == true
        @test cb.state[2].partial == true

        @test haskey(cb, :outputs_meta)
        @test length(cb.outputs_meta) == 1
        @test cb.outputs_meta[1].partial == true

        # Runtime execution with optional missing (null) and partial multi-valued input/output
        resp = _post_callback(handler, (
            output = cb.output,
            outputs = [(id = (type = "disp", index = 1), property = "children")],
            changedPropIds = ["req.value"],
            inputs = [
                (id = "req", property = "value", value = "ok"),
                (id = "opt-in", property = "value", value = nothing),
                [(id = (type = "btn", index = 1), property = "n_clicks", value = 3)]
            ],
            state = [
                (id = "opt-state", property = "data", value = nothing),
                [(id = (type = "meta", page = "p"), property = "data", value = "m")]
            ]
        ))
        @test resp.status == 200
        body = JSON3.read(String(resp.body))
        @test body.response[Symbol("""{"index":1,"type":"disp"}""")].children == "ok|nothing|Any[3]|nothing|Any[\"m\"]"
    end

    @testset "MATCH support & wildcard validation" begin
        # 1. MATCH in Input/State with fixed Output (Dash 4.5.2 #2462)
        app = dash()
        app.layout = html_div([
            html_button("A", id = (type = "btn", index = 1)),
            html_div("L1", id = (type = "lbl", index = 1)),
            html_div(id = "summary")
        ])
        callback!(
            app,
            Output("summary", "children"),
            Input((type = "btn", index = MATCH), "n_clicks"),
            State((type = "lbl", index = MATCH), "children")
        ) do clicks, lbl
            ctx = callback_context()
            return "$(ctx.triggered_id.index):$(lbl):$(clicks)"
        end
        handler = make_handler(app)
        resp = _post_callback(handler, (
            output = "summary.children",
            outputs = (id = "summary", property = "children"),
            changedPropIds = ["""{"index":1,"type":"btn"}.n_clicks"""],
            inputs = [(id = (type = "btn", index = 1), property = "n_clicks", value = 5)],
            state = [(id = (type = "lbl", index = 1), property = "children", value = "L1")]
        ))
        @test resp.status == 200
        @test JSON3.read(String(resp.body)).response.summary.children == "1:L1:5"

        # 2. MATCH in no-output callback
        app2 = dash()
        app2.layout = html_div([
            html_button("A", id = (type = "btn", index = 2)),
            html_div(id = "out")
        ])
        callback!(app2, Input((type = "btn", index = MATCH), "n_clicks")) do n
            tid = callback_context().triggered_id
            set_props("out", (children = "idx=$(tid.index),n=$n",))
        end
        h2 = make_handler(app2)
        deps2 = _get_dependencies(h2)
        resp2 = _post_callback(h2, (
            output = deps2[1].output,
            changedPropIds = ["""{"index":2,"type":"btn"}.n_clicks"""],
            inputs = [(id = (type = "btn", index = 2), property = "n_clicks", value = 7)]
        ))
        @test resp2.status == 200
        b2 = JSON3.read(String(resp2.body))
        @test b2.sideUpdate.out.children == "idx=2,n=7"

        # 3. Dot escaping in NamedTuple IDs uses valid JSON \u002e
        dep_dot = Output((type = "my.type", index = 1), "children")
        id_str = Dash.dependency_string(dep_dot)
        id_part, prop_part = rsplit(id_str, "."; limit = 2)
        @test prop_part == "children"
        @test !occursin("\\.", id_part)
        @test occursin("\\u002e", id_part)
        @test JSON3.read(id_part).type == "my.type"

        # 4. Invalid wildcard combinations rejected
        app_err = dash()
        app_err.layout = html_div(html_div(id = "x"))
        # ALLSMALLER not allowed in Output
        @test_throws ErrorException callback!(
            app_err, Output((type = "a", index = ALLSMALLER), "children"), Input((type = "b", index = MATCH), "value")
        ) do v
            v
        end
        # Mismatched MATCH keys across Outputs
        @test_throws ErrorException callback!(
            app_err,
            [Output((type = "a", index = MATCH), "children"), Output((type = "b", other = MATCH), "children")],
            Input((type = "c", index = MATCH), "value")
        ) do v
            (v, v)
        end
        # ALLSMALLER without matching MATCH in Output
        @test_throws ErrorException callback!(
            app_err,
            Output("x", "children"),
            Input((type = "b", index = ALLSMALLER), "value")
        ) do v
            v
        end
    end

    @testset "No-output callbacks and sideUpdate (set_props)" begin
        side_effect = Ref(0)
        app = dash()
        app.layout = html_div([
            dcc_input(id = "in1", value = "a"),
            dcc_input(id = "in2", value = "b"),
            dcc_input(id = "in3", value = "c"),
            html_div(id = "target"),
            html_div(id = "out")
        ])

        # Flat form: callback!(app, Input(...))
        callback!(app, Input("in1", "value")) do v
            set_props("target", (children = "from-no-output:$v",))
        end

        # Grouped vector form: callback!(app, [Input(...)], State(...))
        callback!(app, [Input("in2", "value")], State("in1", "value")) do v2, s1
            side_effect[] += 1
            if v2 == "update"
                set_props("target", (children = "$v2/$s1",))
            end
            return nothing
        end

        # Regular output returning no_update() + set_props -> 200 with sideUpdate
        callback!(app, Output("out", "children"), Input("in3", "value")) do v
            if v == "side-only"
                set_props("target", (children = "side-from-no-update",))
                return no_update()
            elseif v == "both"
                set_props("target", (children = "side-and-out",))
                return "main-out"
            elseif v == "prevent"
                set_props("target", (children = "ignored-on-prevent",))
                throw(PreventUpdate())
            end
            return no_update()
        end

        handler = make_handler(app)
        deps = _get_dependencies(handler)
        by_output = Dict(d.output => d for d in deps)

        id1 = bytes2hex(SHA.sha256("in1.value"))
        id2 = bytes2hex(SHA.sha256("in2.value"))
        @test by_output[id1].no_output == true
        @test by_output[id2].no_output == true
        @test by_output["out.children"].no_output == false

        # No-output with set_props -> 200 with sideUpdate
        r1 = _post_callback(handler, (
            output = id1,
            changedPropIds = ["in1.value"],
            inputs = [(id = "in1", property = "value", value = "abc")]
        ))
        @test r1.status == 200
        b1 = JSON3.read(String(r1.body))
        @test b1.multi == true
        @test isempty(b1.response)
        @test b1.sideUpdate.target.children == "from-no-output:abc"

        # No-output without set_props -> 204
        r2_noop = _post_callback(handler, (
            output = id2,
            changedPropIds = ["in2.value"],
            inputs = [(id = "in2", property = "value", value = "noop")],
            state = [(id = "in1", property = "value", value = "s1")]
        ))
        @test r2_noop.status == 204
        @test side_effect[] == 1

        # No-output grouped with set_props -> 200
        r2_upd = _post_callback(handler, (
            output = id2,
            changedPropIds = ["in2.value"],
            inputs = [(id = "in2", property = "value", value = "update")],
            state = [(id = "in1", property = "value", value = "s1")]
        ))
        @test r2_upd.status == 200
        @test JSON3.read(String(r2_upd.body)).sideUpdate.target.children == "update/s1"

        # Output returns no_update() + set_props -> 200 with sideUpdate
        r3_side = _post_callback(handler, (
            output = "out.children",
            outputs = (id = "out", property = "children"),
            changedPropIds = ["in3.value"],
            inputs = [(id = "in3", property = "value", value = "side-only")]
        ))
        @test r3_side.status == 200
        b3_side = JSON3.read(String(r3_side.body))
        @test isempty(b3_side.response)
        @test b3_side.sideUpdate.target.children == "side-from-no-update"

        # Output returns value + set_props -> 200 with both response and sideUpdate
        r3_both = _post_callback(handler, (
            output = "out.children",
            outputs = (id = "out", property = "children"),
            changedPropIds = ["in3.value"],
            inputs = [(id = "in3", property = "value", value = "both")]
        ))
        @test r3_both.status == 200
        b3_both = JSON3.read(String(r3_both.body))
        @test b3_both.response.out.children == "main-out"
        @test b3_both.sideUpdate.target.children == "side-and-out"

        # PreventUpdate -> 204
        r3_prev = _post_callback(handler, (
            output = "out.children",
            outputs = (id = "out", property = "children"),
            changedPropIds = ["in3.value"],
            inputs = [(id = "in3", property = "value", value = "prevent")]
        ))
        @test r3_prev.status == 204

        # no_update() without set_props -> 204
        r3_none = _post_callback(handler, (
            output = "out.children",
            outputs = (id = "out", property = "children"),
            changedPropIds = ["in3.value"],
            inputs = [(id = "in3", property = "value", value = "other")]
        ))
        @test r3_none.status == 204

        # Clientside string no-output callback
        app_cs_noout = dash()
        app_cs_noout.layout = html_div(dcc_input(id = "in1"))
        callback!("function(v){ console.log(v); }", app_cs_noout, Input("in1", "value"))
        cb_cs = first(values(app_cs_noout.callbacks))
        @test cb_cs.func isa ClientsideFunction
        @test cb_cs.func.namespace == "_dashprivate_clientside_funcs"
    end

    @testset "running=[(Output(...), during, after)]" begin
        app = dash()
        app.layout = html_div([
            html_button("Go", id = "btn"),
            html_div(id = "status"),
            html_div(id = "out"),
            html_button("Row", id = (type = "row-btn", index = 1)),
            html_div(id = (type = "row-out", index = 1))
        ])
        callback!(
            app,
            Output("out", "children"),
            Input("btn", "n_clicks");
            running = [
                (Output("btn", "disabled"), true, false),
                (Output("status", "children"), "Loading...", "Idle")
            ]
        ) do n
            "done:$n"
        end
        # Single 3-tuple shorthand with MATCH wildcard
        callback!(
            app,
            Output((type = "row-out", index = MATCH), "children"),
            Input((type = "row-btn", index = MATCH), "n_clicks");
            running = (Output((type = "row-btn", index = MATCH), "disabled"), true, false)
        ) do n
            "row:$n"
        end

        handler = make_handler(app)
        deps = _get_dependencies(handler)
        by_out = Dict(d.output => d for d in deps)

        spec1 = by_out["out.children"]
        @test haskey(spec1, :running)
        @test spec1.running.running[Symbol("btn.disabled")] == true
        @test spec1.running.runningOff[Symbol("btn.disabled")] == false
        @test spec1.running.running[Symbol("status.children")] == "Loading..."
        @test spec1.running.runningOff[Symbol("status.children")] == "Idle"

        row_key = """{"index":["MATCH"],"type":"row-out"}.children"""
        spec2 = by_out[row_key]
        btn_pmc_key = Symbol("""{"index":["MATCH"],"type":"row-btn"}.disabled""")
        @test spec2.running.running[btn_pmc_key] == true
        @test spec2.running.runningOff[btn_pmc_key] == false

        # Invalid running rejected
        @test_throws ErrorException callback!(
            app, Output("status", "children"), Input("btn", "n_clicks");
            running = [("not-an-output", true, false)]
        ) do n
            n
        end
    end

    @testset "Request forwarding to CallbackContext" begin
        captured = Ref{Any}(nothing)
        app = dash()
        app.layout = html_div([dcc_input(id = "in1"), html_div(id = "out")])
        callback!(app, Output("out", "children"), Input("in1", "value")) do v
            ctx = callback_context()
            captured[] = (
                triggered_id = ctx.triggered_id,
                header = get(ctx.headers, "X-Test-Header", ""),
                cookie = get(ctx.cookies, "sid", ""),
                path = ctx.path,
                q = get(ctx.args, "foo", ""),
                origin = ctx.origin
            )
            return v
        end
        handler = make_handler(app)
        resp = _post_callback(
            handler,
            (
                output = "out.children",
                outputs = (id = "out", property = "children"),
                changedPropIds = ["in1.value"],
                inputs = [(id = "in1", property = "value", value = "val")]
            );
            headers = [
                "X-Test-Header" => "hello",
                "Cookie" => "sid=abc123",
                "Origin" => "http://localhost:8050"
            ],
            target = "/_dash-update-component?foo=bar"
        )
        @test resp.status == 200
        @test captured[].triggered_id == "in1"
        @test captured[].header == "hello"
        @test captured[].cookie == "abc123"
        @test captured[].path == "/_dash-update-component?foo=bar"
        @test captured[].q == "bar"
        @test captured[].origin == "http://localhost:8050"
    end

    @testset "on_error (per-callback + app.on_error fallback)" begin
        captured_ctx = Ref{Any}(nothing)

        app = dash()
        app.layout = html_div([
            dcc_input(id = "in1"),
            dcc_input(id = "in2"),
            dcc_input(id = "in3"),
            html_div(id = "out1"),
            html_div(id = "out2"),
            html_div(id = "err-banner")
        ])

        # 1. Per-callback on_error returning fallback output value and reading callback_context
        callback!(
            app, Output("out1", "children"), Input("in1", "value");
            on_error = err -> begin
                ctx = callback_context()
                captured_ctx[] = (
                    triggered_id = ctx.triggered_id,
                    val = ctx.inputs["in1.value"],
                    header = get(ctx.headers, "X-Err", "")
                )
                return "recovered:$(err.msg)"
            end
        ) do v
            v == "prevent" && throw(PreventUpdate())
            error("boom:$v")
        end

        # 2. Per-callback on_error using set_props and returning nothing -> 200 with sideUpdate
        callback!(
            app, Output("out2", "children"), Input("in2", "value");
            on_error = err -> begin
                if err.msg == "side"
                    set_props("err-banner", (children = "banner:$(err.msg)",))
                end
                return nothing
            end
        ) do v
            error(v)
        end

        # 3. No-output callback with on_error calling set_props
        callback!(
            app, Input("in3", "value");
            on_error = err -> set_props("err-banner", (children = "no-out-err:$(err.msg)",))
        ) do v
            error("no-out:$v")
        end

        handler = make_handler(app)

        # Fallback return value + context preserved
        r1 = _post_callback(
            handler,
            (
                output = "out1.children",
                outputs = (id = "out1", property = "children"),
                changedPropIds = ["in1.value"],
                inputs = [(id = "in1", property = "value", value = "bad")]
            );
            headers = ["X-Err" => "yes"]
        )
        @test r1.status == 200
        @test JSON3.read(String(r1.body)).response.out1.children == "recovered:boom:bad"
        @test captured_ctx[].triggered_id == "in1"
        @test captured_ctx[].val == "bad"
        @test captured_ctx[].header == "yes"

        # PreventUpdate bypasses on_error -> 204
        captured_ctx[] = nothing
        r1_prev = _post_callback(handler, (
            output = "out1.children",
            outputs = (id = "out1", property = "children"),
            changedPropIds = ["in1.value"],
            inputs = [(id = "in1", property = "value", value = "prevent")]
        ))
        @test r1_prev.status == 204
        @test isnothing(captured_ctx[])

        # on_error sets sideUpdate and returns nothing -> 200 with sideUpdate
        r2_side = _post_callback(handler, (
            output = "out2.children",
            outputs = (id = "out2", property = "children"),
            changedPropIds = ["in2.value"],
            inputs = [(id = "in2", property = "value", value = "side")]
        ))
        @test r2_side.status == 200
        b2_side = JSON3.read(String(r2_side.body))
        @test isempty(b2_side.response)
        @test b2_side.sideUpdate[Symbol("err-banner")].children == "banner:side"

        # on_error returns nothing without set_props -> 204
        r2_silent = _post_callback(handler, (
            output = "out2.children",
            outputs = (id = "out2", property = "children"),
            changedPropIds = ["in2.value"],
            inputs = [(id = "in2", property = "value", value = "silent")]
        ))
        @test r2_silent.status == 204

        # No-output callback on_error calls set_props -> 200 with sideUpdate
        id3 = bytes2hex(SHA.sha256("in3.value"))
        r3 = _post_callback(handler, (
            output = id3,
            changedPropIds = ["in3.value"],
            inputs = [(id = "in3", property = "value", value = "x")]
        ))
        @test r3.status == 200
        @test JSON3.read(String(r3.body)).sideUpdate[Symbol("err-banner")].children == "no-out-err:no-out:x"

        # app.on_error fallback + per-callback precedence
        if hasfield(Dash.DashApp, :on_error)
            app_fallback = dash(on_error = err -> "app-fallback:$(err.msg):$(callback_context().triggered_id)")
            app_fallback.layout = html_div([dcc_input(id = "in1"), html_div(id = "out1"), html_div(id = "out2")])
            callback!(app_fallback, Output("out1", "children"), Input("in1", "value")) do v
                error("from-cb1")
            end
            callback!(
                app_fallback, Output("out2", "children"), Input("in1", "value");
                on_error = err -> "cb-override:$(err.msg)"
            ) do v
                error("from-cb2")
            end
            hf = make_handler(app_fallback)
            rf1 = _post_callback(hf, (
                output = "out1.children",
                outputs = (id = "out1", property = "children"),
                changedPropIds = ["in1.value"],
                inputs = [(id = "in1", property = "value", value = "v")]
            ))
            @test rf1.status == 200
            @test JSON3.read(String(rf1.body)).response.out1.children == "app-fallback:from-cb1:in1"

            rf2 = _post_callback(hf, (
                output = "out2.children",
                outputs = (id = "out2", property = "children"),
                changedPropIds = ["in1.value"],
                inputs = [(id = "in1", property = "value", value = "v")]
            ))
            @test rf2.status == 200
            @test JSON3.read(String(rf2.body)).response.out2.children == "cb-override:from-cb2"
        else
            # Exercise fallback path with a lightweight app shim having callbacks + on_error
            app_base = dash()
            app_base.layout = html_div([dcc_input(id = "in1"), html_div(id = "out1"), html_div(id = "out2")])
            callback!(app_base, Output("out1", "children"), Input("in1", "value")) do v
                error("from-cb1")
            end
            callback!(
                app_base, Output("out2", "children"), Input("in1", "value");
                on_error = err -> "cb-override:$(err.msg)"
            ) do v
                error("from-cb2")
            end
            mock_app = (
                callbacks = app_base.callbacks,
                on_error = err -> "app-fallback:$(err.msg):$(callback_context().triggered_id)"
            )
            ctx = Dash.CallbackContext(
                HTTP.Response(200),
                Any[(id = "out1", property = "children")],
                Any[(id = "in1", property = "value", value = "v")],
                Any[],
                Any["in1.value"]
            )
            res1 = Dash.with_callback_context(ctx) do
                Dash.process_callback_call(
                    mock_app, Symbol("out1.children"),
                    [(id = "out1", property = "children")],
                    [(id = "in1", property = "value", value = "v")], []
                )
            end
            @test res1[:response]["out1"][:children] == "app-fallback:from-cb1:in1"

            res2 = Dash.with_callback_context(ctx) do
                Dash.process_callback_call(
                    mock_app, Symbol("out2.children"),
                    [(id = "out2", property = "children")],
                    [(id = "in1", property = "value", value = "v")], []
                )
            end
            @test res2[:response]["out2"][:children] == "cb-override:from-cb2"
        end
    end

end
