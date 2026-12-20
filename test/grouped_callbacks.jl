using Test
using Dash
const HTTP = Dash.HTTP
const JSON3 = Dash.JSON3

const _HAS_CTX_GROUPING = hasfield(Dash.CallbackContext, :args_grouping)

function _post_callback(handler, payload)
    req = HTTP.Request("POST", "/_dash-update-component", [], Vector{UInt8}(JSON3.write(payload)))
    return Dash.HttpHelpers.handle(handler, req)
end

function _get_dependencies(handler)
    resp = Dash.HttpHelpers.handle(handler, HTTP.Request("GET", "/_dash-dependencies"))
    @test resp.status == 200
    return JSON3.read(String(resp.body))
end

mutable struct _MockGroupedContext
    outputs_list::Vector{Any}
    inputs_list::Vector{Any}
    states_list::Vector{Any}
    triggered_prop_ids::Dict{String, Dash.IdTypes}
    args_grouping::Any
    outputs_grouping::Any
    using_args_grouping::Bool
    using_outputs_grouping::Bool
end

@testset "grouped callback! NamedTuple basic and return ordering" begin
    app = dash()
    app.layout = html_div() do
        dcc_input(id = "book", value = "Dune"),
        dcc_input(id = "count", value = 1),
        html_div(id = "summary"),
        html_div(id = "detail")
    end

    seen_ctx = Ref{Any}(nothing)
    callback!(
        app;
        outputs = (summary = Output("summary", "children"), detail = Output("detail", "children")),
        inputs = (book = Input("book", "value"), count = Input("count", "value")),
    ) do args
        ctx = callback_context()
        if _HAS_CTX_GROUPING
            seen_ctx[] = (
                args_grouping = ctx.args_grouping,
                outputs_grouping = ctx.outputs_grouping,
                using_args_grouping = ctx.using_args_grouping,
                using_outputs_grouping = ctx.using_outputs_grouping,
            )
        end
        # Return keys in reverse order to verify flattening by declared names.
        return (detail = "Copies: $(args.count)", summary = "Book: $(args.book)")
    end

    handler = make_handler(app)
    deps = _get_dependencies(handler)
    @test length(deps) == 1
    @test deps[1].output == "..summary.children...detail.children.."
    @test [d.id for d in deps[1].inputs] == ["book", "count"]

    resp = _post_callback(
        handler,
        (
            output = "..summary.children...detail.children..",
            outputs = [
                (id = "summary", property = "children"),
                (id = "detail", property = "children"),
            ],
            changedPropIds = ["book.value"],
            inputs = [
                (id = "book", property = "value", value = "Dune"),
                (id = "count", property = "value", value = 3),
            ],
            state = [],
        ),
    )
    @test resp.status == 200
    body = JSON3.read(String(resp.body))
    @test body.response.summary.children == "Book: Dune"
    @test body.response.detail.children == "Copies: 3"

    if _HAS_CTX_GROUPING
        c = seen_ctx[]
        @test c.using_args_grouping === true
        @test c.using_outputs_grouping === true
        @test c.args_grouping.book == (id = "book", property = "value", value = "Dune", str_id = "book", triggered = true)
        @test c.args_grouping.count == (id = "count", property = "value", value = 3, str_id = "count", triggered = false)
        @test c.outputs_grouping == (
            summary = (id = "summary", property = "children"),
            detail = (id = "detail", property = "children"),
        )
    end
end

@testset "grouped callback! nested trees and mixed State order" begin
    app = dash()
    app.layout = html_div() do
        dcc_input(id = "prefix", value = ">>"),
        dcc_input(id = "book", value = "Dune"),
        dcc_input(id = "author", value = "Herbert"),
        dcc_input(id = "count", value = 2),
        dcc_input(id = "tag", value = "sci-fi"),
        html_div(id = "head"),
        html_div(id = "meta"),
        html_div(id = "foot")
    end

    observed_order = Ref{Any}(nothing)
    callback!(
        app;
        outputs = (
            card = Dict("head" => Output("head", "children"), "meta" => Output("meta", "children")),
            foot = (Output("foot", "children"),),
        ),
        inputs = (
            prefix = State("prefix", "value"),
            book = Input("book", "value"),
            nested = Dict(
                "pair" => (State("author", "value"), Input("count", "value")),
                "tags" => [State("tag", "value")],
            ),
        ),
    ) do args
        observed_order[] = keys(args)
        author, count = args.nested["pair"]
        tag = args.nested["tags"][1]
        return (
            card = Dict(
                "head" => "$(args.prefix) $(args.book)",
                "meta" => "$(author) ($(count))",
            ),
            foot = (tag,),
        )
    end

    handler = make_handler(app)
    deps = _get_dependencies(handler)
    @test [d.id for d in deps[1].inputs] == ["book", "count"]
    @test [d.id for d in deps[1].state] == ["prefix", "author", "tag"]
    out_id = deps[1].output

    # Build matching outputs list from the registered flat order.
    cb = app.callbacks[Symbol(out_id)]
    out_specs = [(id = o.id, property = o.property) for o in cb.dependencies.output]

    resp = _post_callback(
        handler,
        (
            output = out_id,
            outputs = out_specs,
            changedPropIds = ["count.value"],
            inputs = [
                (id = "book", property = "value", value = "Dune"),
                (id = "count", property = "value", value = 4),
            ],
            state = [
                (id = "prefix", property = "value", value = "Read:"),
                (id = "author", property = "value", value = "Frank Herbert"),
                (id = "tag", property = "value", value = "classic"),
            ],
        ),
    )
    @test resp.status == 200
    @test observed_order[] == (:prefix, :book, :nested)
    body = JSON3.read(String(resp.body))
    @test body.response.head.children == "Read: Dune"
    @test body.response.meta.children == "Frank Herbert (4)"
    @test body.response.foot.children == "classic"
end

@testset "grouped callback! separate state keyword and single scalar leaves" begin
    app = dash()
    app.layout = html_div() do
        dcc_input(id = "book", value = "Dune"),
        dcc_input(id = "note", value = "hardcover"),
        html_div(id = "out")
    end

    seen_grouping = Ref{Any}(nothing)
    callback!(
        app;
        outputs = Output("out", "children"),
        inputs = (book = Input("book", "value"),),
        state = (note = State("note", "value"),),
    ) do args, st
        if _HAS_CTX_GROUPING
            seen_grouping[] = callback_context().args_grouping
        end
        return "$(args.book) [$(st.note)]"
    end

    handler = make_handler(app)
    resp = _post_callback(
        handler,
        (
            output = "out.children",
            outputs = (id = "out", property = "children"),
            changedPropIds = ["book.value"],
            inputs = [(id = "book", property = "value", value = "Dune")],
            state = [(id = "note", property = "value", value = "signed")],
        ),
    )
    @test resp.status == 200
    body = JSON3.read(String(resp.body))
    @test body.response.out.children == "Dune [signed]"
    if _HAS_CTX_GROUPING
        @test seen_grouping[].inputs.book.triggered === true
        @test seen_grouping[].state.note.value == "signed"
        @test seen_grouping[].state.note.triggered === false
    end
end

@testset "grouped callback! no_update whole, leaf, and nested group" begin
    app = dash()
    app.layout = html_div() do
        dcc_input(id = "mode", value = "all"),
        html_div(id = "a"),
        html_div(id = "b"),
        html_div(id = "c")
    end

    callback!(
        app;
        outputs = (
            group = (a = Output("a", "children"), b = Output("b", "children")),
            c = Output("c", "children"),
        ),
        inputs = (mode = Input("mode", "value"),),
    ) do args
        if args.mode == "none"
            return no_update()
        elseif args.mode == "skip-group"
            return (group = no_update(), c = "only-c")
        elseif args.mode == "skip-leaf"
            return (group = (a = "only-a", b = no_update()), c = no_update())
        end
        return (group = (a = "A", b = "B"), c = "C")
    end

    handler = make_handler(app)
    out_id = "..a.children...b.children...c.children.."
    outputs_spec = [
        (id = "a", property = "children"),
        (id = "b", property = "children"),
        (id = "c", property = "children"),
    ]

    r_none = _post_callback(handler, (output = out_id, outputs = outputs_spec, changedPropIds = ["mode.value"], inputs = [(id = "mode", property = "value", value = "none")]))
    @test r_none.status == 204

    r_group = _post_callback(handler, (output = out_id, outputs = outputs_spec, changedPropIds = ["mode.value"], inputs = [(id = "mode", property = "value", value = "skip-group")]))
    @test r_group.status == 200
    b_group = JSON3.read(String(r_group.body))
    @test !haskey(b_group.response, :a)
    @test !haskey(b_group.response, :b)
    @test b_group.response.c.children == "only-c"

    r_leaf = _post_callback(handler, (output = out_id, outputs = outputs_spec, changedPropIds = ["mode.value"], inputs = [(id = "mode", property = "value", value = "skip-leaf")]))
    @test r_leaf.status == 200
    b_leaf = JSON3.read(String(r_leaf.body))
    @test b_leaf.response.a.children == "only-a"
    @test !haskey(b_leaf.response, :b)
    @test !haskey(b_leaf.response, :c)
end

@testset "grouped callback! nested wildcards ALL and MATCH" begin
    app = dash()
    app.layout = html_div() do
        dcc_input(id = (type = "item-in", index = 1), value = "a"),
        dcc_input(id = (type = "item-in", index = 2), value = "b"),
        html_div(id = (type = "item-out", index = 1)),
        html_div(id = (type = "item-out", index = 2)),
        html_div(id = "total")
    end

    seen_ctx = Ref{Any}(nothing)
    callback!(
        app;
        outputs = (
            items = Output((type = "item-out", index = ALL), "children"),
            total = Output("total", "children"),
        ),
        inputs = (
            items = Input((type = "item-in", index = ALL), "value"),
        ),
    ) do args
        if _HAS_CTX_GROUPING
            seen_ctx[] = (
                args_grouping = callback_context().args_grouping,
                outputs_grouping = callback_context().outputs_grouping,
            )
        end
        return (
            items = ["val:$(v)" for v in args.items],
            total = length(args.items),
        )
    end

    handler = make_handler(app)
    out_id = "..{\"index\":[\"ALL\"],\"type\":\"item-out\"}.children...total.children.."
    changed = "{\"index\":2,\"type\":\"item-in\"}.value"
    resp = _post_callback(
        handler,
        (
            output = out_id,
            outputs = [
                [
                    (id = (index = 1, type = "item-out"), property = "children"),
                    (id = (index = 2, type = "item-out"), property = "children"),
                ],
                (id = "total", property = "children"),
            ],
            changedPropIds = [changed],
            inputs = [
                [
                    (id = (index = 1, type = "item-in"), property = "value", value = "first"),
                    (id = (index = 2, type = "item-in"), property = "value", value = "second"),
                ],
            ],
        ),
    )
    @test resp.status == 200
    body = JSON3.read(String(resp.body))
    @test body.response[Symbol("{\"index\":1,\"type\":\"item-out\"}")].children == "val:first"
    @test body.response[Symbol("{\"index\":2,\"type\":\"item-out\"}")].children == "val:second"
    @test body.response.total.children == 2

    if _HAS_CTX_GROUPING
        ag = seen_ctx[].args_grouping.items
        @test length(ag) == 2
        @test ag[1] == (id = (index = 1, type = "item-in"), property = "value", value = "first", str_id = "{\"index\":1,\"type\":\"item-in\"}", triggered = false)
        @test ag[2] == (id = (index = 2, type = "item-in"), property = "value", value = "second", str_id = "{\"index\":2,\"type\":\"item-in\"}", triggered = true)
        og = seen_ctx[].outputs_grouping
        @test og.total == (id = "total", property = "children")
        @test og.items == [
            (id = (index = 1, type = "item-out"), property = "children"),
            (id = (index = 2, type = "item-out"), property = "children"),
        ]
    end
end

@testset "grouped callback! kwargs forwarding, no-output, and validation" begin
    app = dash()
    app.layout = html_div() do
        dcc_input(id = "in", value = "x"),
        html_button(id = "btn", children = "Go"),
        html_div(id = "out1"),
        html_div(id = "out2"),
        html_div(id = "side")
    end

    # Forward prevent_initial_call and running kwargs.
    callback!(
        app;
        outputs = (out = Output("out1", "children"),),
        inputs = (x = Input("in", "value"),),
        prevent_initial_call = true,
        running = [(Output("btn", "disabled"), true, false)],
    ) do args
        return (out = args.x,)
    end

    # No-output grouped callback using set_props.
    callback!(
        app;
        inputs = (clicks = Input("btn", "n_clicks"),),
        prevent_initial_call = true,
    ) do args
        set_props("side", (children = "clicks=$(args.clicks)",))
        return nothing
    end

    # Positional callback! still works without conflict.
    callback!(app, Output("out2", "children"), Input("in", "value")) do v
        return "pos:$(v)"
    end

    handler = make_handler(app)
    deps = _get_dependencies(handler)
    grouped_dep = only(filter(d -> d.output == "..out1.children..", deps))
    @test grouped_dep.prevent_initial_call === true
    @test grouped_dep.running.running["btn.disabled"] === true
    @test grouped_dep.running.runningOff["btn.disabled"] === false

    no_out_dep = only(filter(d -> d.no_output === true, deps))
    r_side = _post_callback(
        handler,
        (
            output = no_out_dep.output,
            changedPropIds = ["btn.n_clicks"],
            inputs = [(id = "btn", property = "n_clicks", value = 5)],
        ),
    )
    @test r_side.status == 200
    @test JSON3.read(String(r_side.body)).sideUpdate.side.children == "clicks=5"

    # Shape validation errors.
    app_err = dash()
    app_err.layout = html_div() do
        dcc_input(id = "x", value = 1),
        html_div(id = "o1"),
        html_div(id = "o2")
    end
    callback!(
        app_err;
        outputs = (a = Output("o1", "children"), b = Output("o2", "children")),
        inputs = (x = Input("x", "value"),),
    ) do args
        args.x == 1 && return (a = 1,)                # missing key
        args.x == 2 && return (a = 1, b = 2, c = 3)   # extra key
        return [1, 2]                                  # wrong container type
    end
    out_sym = Symbol("..o1.children...o2.children..")
    out_specs = [(id = "o1", property = "children"), (id = "o2", property = "children")]
    @test_throws Dash.InvalidCallbackReturnValue Dash.process_callback_call(app_err, out_sym, out_specs, [(value = 1,)], [])
    @test_throws Dash.InvalidCallbackReturnValue Dash.process_callback_call(app_err, out_sym, out_specs, [(value = 2,)], [])
    @test_throws Dash.InvalidCallbackReturnValue Dash.process_callback_call(app_err, out_sym, out_specs, [(value = 3,)], [])

    # Registration validation errors.
    @test_throws ErrorException callback!(app_err; outputs = Output("o1", "children"), inputs = (a = Output("o2", "children"),)) do args
        args
    end
    @test_throws ErrorException callback!(app_err; outputs = Output("o1", "children"), inputs = Input("x", "value"), state = Input("x", "value")) do a, b
        a
    end
    @test_throws ErrorException callback!(app_err; outputs = Output("o1", "children"), inputs = (x = Input("x", "value"),)) do a, b
        a
    end
    @test isempty(Test.detect_ambiguities(Dash))
end

@testset "grouped callback! context grouping builder" begin
    flat_inputs = Input[]
    flat_states = State[]
    in_schema = Dash._compile_arg_schema(
        (
            note = State("note", "value"),
            book = Input("book", "value"),
            tags = Input((type = "tag", index = ALL), "value"),
        ),
        flat_inputs,
        flat_states;
    )
    flat_outputs = Output[]
    out_schema = Dash._compile_output_schema(
        (
            summary = Output("summary", "children"),
            items = Output((type = "out", index = ALL), "children"),
        ),
        flat_outputs,
    )

    changed_tag = "{\"index\":2,\"type\":\"tag\"}.value"
    mock = _MockGroupedContext(
        Any[
            (id = "summary", property = "children@abc"),
            [
                (id = Dict("type" => "out", "index" => 1), property = "children"),
                (id = Dict("type" => "out", "index" => 2), property = "children"),
            ],
        ],
        Any[
            (id = "book", property = "value", value = "Dune"),
            [
                (id = Dict("type" => "tag", "index" => 1), property = "value", value = "sci-fi"),
                (id = Dict("type" => "tag", "index" => 2), property = "value", value = "classic"),
            ],
        ],
        Any[
            (id = "note", property = "value", value = "1st"),
        ],
        Dict{String, Dash.IdTypes}(changed_tag => (index = 2, type = "tag")),
        nothing,
        nothing,
        false,
        false,
    )

    Dash._populate_grouped_context!(mock, in_schema, nothing, out_schema, true, true)
    @test mock.using_args_grouping === true
    @test mock.using_outputs_grouping === true
    @test keys(mock.args_grouping) == (:note, :book, :tags)
    @test mock.args_grouping.note == (id = "note", property = "value", value = "1st", str_id = "note", triggered = false)
    @test mock.args_grouping.book == (id = "book", property = "value", value = "Dune", str_id = "book", triggered = false)
    @test mock.args_grouping.tags == [
        (id = (index = 1, type = "tag"), property = "value", value = "sci-fi", str_id = "{\"index\":1,\"type\":\"tag\"}", triggered = false),
        (id = (index = 2, type = "tag"), property = "value", value = "classic", str_id = "{\"index\":2,\"type\":\"tag\"}", triggered = true),
    ]
    @test mock.outputs_grouping == (
        summary = (id = "summary", property = "children"),
        items = [
            (id = (index = 1, type = "out"), property = "children"),
            (id = (index = 2, type = "out"), property = "children"),
        ],
    )
end
