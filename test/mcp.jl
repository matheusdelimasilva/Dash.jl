using Test
using Dash
using Dash: HTTP, JSON3, make_handler, HttpHelpers, Hooks, set_props, callback_context

# Load src/mcp/mcp.jl into Dash before src/Dash.jl wires the include/exports.
if !isdefined(Dash, :enable_mcp!)
    Base.include(Dash, joinpath(@__DIR__, "..", "src", "mcp", "mcp.jl"))
end

using Dash: enable_mcp!, configure_mcp!, mcp_tool!, mcp_prompt!, MCP_PROTOCOL_VERSION

function _mcp_post(
    handler,
    method::AbstractString,
    params = Dict{String, Any}();
    path::AbstractString = "/_mcp",
    request_id = 1,
    session_id::Union{Nothing, AbstractString} = nothing,
    include_id::Bool = true,
    content_type::AbstractString = "application/json",
)
    body_dict = Dict{String, Any}(
        "jsonrpc" => "2.0",
        "method" => method,
        "params" => params,
    )
    if include_id
        body_dict["id"] = request_id
    end
    headers = Pair{String, String}["Content-Type" => content_type]
    if !isnothing(session_id)
        push!(headers, "Mcp-Session-Id" => session_id)
    end
    req = HTTP.Request("POST", path, headers, JSON3.write(body_dict))
    return HttpHelpers.handle(handler, req)
end

function _mcp_rpc(handler, method::AbstractString, params = Dict{String, Any}(); kwargs...)
    resp = _mcp_post(handler, method, params; kwargs...)
    @test resp.status == 200
    return JSON3.read(String(copy(resp.body)))
end

@testset "MCP Server" begin
    Hooks.clear!()

    @testset "Streamable HTTP transport, initialize, session & notifications" begin
        Hooks.clear!()
        app = dash()
        app.layout = html_div([
            dcc_dropdown(id = "fruit", options = ["apple", "banana"], value = "apple"),
            html_div(id = "out"),
        ])
        callback!(app, Output("out", "children"), Input("fruit", "value")) do val
            "Selected: $(val)"
        end
        enable_mcp!(app)
        handler = make_handler(app)

        # initialize
        init_resp = _mcp_post(handler, "initialize"; request_id = 1)
        @test init_resp.status == 200
        session_id = HTTP.header(init_resp, "Mcp-Session-Id", "")
        @test !isempty(session_id)

        init_body = JSON3.read(String(copy(init_resp.body)))
        @test init_body[:jsonrpc] == "2.0"
        @test init_body[:id] == 1
        @test init_body[:result][:protocolVersion] == MCP_PROTOCOL_VERSION
        @test init_body[:result][:serverInfo][:name] == "Plotly Dash"
        @test init_body[:result][:capabilities][:tools][:listChanged] == true
        @test init_body[:result][:capabilities][:resources][:listChanged] == true
        @test occursin("stateless", init_body[:result][:instructions])

        # Notification returns 202 with empty body
        notif_resp = _mcp_post(handler, "notifications/initialized"; include_id = false, session_id = session_id)
        @test notif_resp.status == 202
        @test isempty(notif_resp.body)

        # GET returns SSE stream with session header
        get_resp = HttpHelpers.handle(handler, HTTP.Request("GET", "/_mcp"))
        @test get_resp.status == 200
        @test occursin("text/event-stream", HTTP.header(get_resp, "Content-Type", ""))
        @test HTTP.header(get_resp, "Mcp-Session-Id", "") == session_id
        @test String(copy(get_resp.body)) == ": mcp stream open\n\n"

        # DELETE returns 405
        del_resp = HttpHelpers.handle(handler, HTTP.Request("DELETE", "/_mcp"))
        @test del_resp.status == 405

        # Wrong Content-Type returns 415
        bad_ct = _mcp_post(handler, "tools/list"; content_type = "text/plain")
        @test bad_ct.status == 415

        # Invalid JSON returns 400
        bad_json = HttpHelpers.handle(
            handler,
            HTTP.Request("POST", "/_mcp", ["Content-Type" => "application/json"], "{not json"),
        )
        @test bad_json.status == 400

        # Stale session transparently recovers with list_changed notifications
        mcp_state = Dash._get_mcp_state(app)
        ver = Ref("hash_v1")
        mcp_state.session_provider = () -> ver[]
        init2 = _mcp_post(handler, "initialize"; request_id = 10)
        @test HTTP.header(init2, "Mcp-Session-Id", "") == "hash_v1"

        ver[] = "hash_v2"
        stale_resp = _mcp_post(handler, "tools/list"; request_id = 11, session_id = "hash_v1")
        @test stale_resp.status == 200
        @test HTTP.header(stale_resp, "Mcp-Session-Id", "") == "hash_v2"
        stale_body = JSON3.read(String(copy(stale_resp.body)))
        @test stale_body isa AbstractVector
        @test length(stale_body) == 3
        @test stale_body[1][:method] == "notifications/tools/list_changed"
        @test stale_body[2][:method] == "notifications/resources/list_changed"
        @test stale_body[3][:id] == 11
        @test haskey(stale_body[3], :result)

        # Disabled app at same path gets 404
        other_app = dash()
        other_app.layout = html_div("no mcp")
        other_handler = make_handler(other_app)
        disabled_resp = _mcp_post(other_handler, "initialize")
        @test disabled_resp.status == 404
    end

    @testset "tools/list, tools/call (callbacks, State, multi-output, set_props, errors)" begin
        Hooks.clear!()
        app = dash()
        app.layout = html_div([
            html_label("Pick a fruit", htmlFor = "fruit"),
            dcc_dropdown(id = "fruit", options = ["apple", "banana"], value = "apple"),
            dcc_input(id = "prefix", value = "Item"),
            html_div(id = "out"),
            html_div(id = "out2"),
            html_button(id = "side-btn", n_clicks = 0),
            html_div(id = "side-display"),
            html_div(id = "err-out"),
        ])

        function describe_fruit(fruit_val, prefix_val)
            return ("$(prefix_val): $(fruit_val)", uppercase(string(fruit_val)))
        end
        callback!(
            describe_fruit,
            app,
            [Output("out", "children"), Output("out2", "children")],
            Input("fruit", "value"),
            State("prefix", "value"),
        )

        function trigger_side_effect(n)
            ctx = callback_context()
            set_props("side-display", (children = "Triggered $(ctx.triggered_id) #$(n)",))
            return nothing
        end
        callback!(trigger_side_effect, app, Input("side-btn", "n_clicks"))

        function failing_cb(v)
            v == "boom" && error("exploded")
            v == "stop" && throw(PreventUpdate())
            return "ok:$(v)"
        end
        callback!(failing_cb, app, Output("err-out", "children"), Input("prefix", "value"))

        enable_mcp!(app)
        handler = make_handler(app)

        # tools/list
        list_res = _mcp_rpc(handler, "tools/list"; request_id = 2)
        tools = list_res[:result][:tools]
        tool_names = [t[:name] for t in tools]
        @test "describe_fruit" in tool_names
        @test "trigger_side_effect" in tool_names
        @test "failing_cb" in tool_names
        @test "get_dash_component" in tool_names

        # Check inputSchema, HTML label description, and component props description
        df_tool = first(t for t in tools if t[:name] == "describe_fruit")
        props = df_tool[:inputSchema][:properties]
        @test haskey(props, :fruit_val)
        @test haskey(props, :prefix_val)
        @test any(s -> get(s, :type, nothing) == "string", props[:fruit_val][:anyOf])
        @test occursin("Labeled with: Pick a fruit", props[:fruit_val][:description])
        @test occursin("options:", props[:fruit_val][:description])
        @test occursin("Returns 2 outputs:", df_tool[:description])

        # Call multi-output callback with State
        call_res = _mcp_rpc(
            handler,
            "tools/call",
            Dict("name" => "describe_fruit", "arguments" => Dict("fruit_val" => "banana", "prefix_val" => "Fresh"));
            request_id = 3,
        )
        sc = call_res[:result][:structuredContent]
        @test sc[:response][:out][:children] == "Fresh: banana"
        @test sc[:response][:out2][:children] == "BANANA"
        @test call_res[:result][:isError] == false

        # Call no-output callback using set_props and callback_context
        side_res = _mcp_rpc(
            handler,
            "tools/call",
            Dict("name" => "trigger_side_effect", "arguments" => Dict("n" => 5));
            request_id = 4,
        )
        @test side_res[:result][:structuredContent][:sideUpdate][Symbol("side-display")][:children] == "Triggered side-btn #5"

        # Callback error returns isError = true inside CallToolResult
        err_res = _mcp_rpc(
            handler,
            "tools/call",
            Dict("name" => "failing_cb", "arguments" => Dict("v" => "boom"));
            request_id = 5,
        )
        @test err_res[:result][:isError] == true
        @test occursin("exploded", err_res[:result][:content][1][:text])

        # PreventUpdate returns isError = true
        prev_res = _mcp_rpc(
            handler,
            "tools/call",
            Dict("name" => "failing_cb", "arguments" => Dict("v" => "stop"));
            request_id = 6,
        )
        @test prev_res[:result][:isError] == true

        # Unknown tool returns JSON-RPC -32601 error
        unk_res = _mcp_rpc(
            handler,
            "tools/call",
            Dict("name" => "does_not_exist", "arguments" => Dict());
            request_id = 7,
        )
        @test haskey(unk_res, :error)
        @test unk_res[:error][:code] == -32601

        # Unknown RPC method returns JSON-RPC error
        bad_method = _mcp_rpc(handler, "unknown/method"; request_id = 8)
        @test haskey(bad_method, :error)
        @test bad_method[:error][:code] == -32601
    end

    @testset "get_dash_component and tabular markdown formatting" begin
        Hooks.clear!()
        app = dash()
        app.layout = html_div([
            html_label("Select metric", htmlFor = "metric-dd"),
            dcc_dropdown(id = "metric-dd", options = ["rev", "cost"], value = "rev"),
            dash_datatable(id = "tbl", data = [Dict("k" => "rev", "v" => 10)]),
        ])
        callback!(app, Output("tbl", "data"), Input("metric-dd", "value")) do metric
            return [Dict("metric" => metric, "amount" => 42), Dict("metric" => metric, "amount" => 99)]
        end
        enable_mcp!(app)
        handler = make_handler(app)

        # Query specific property
        comp_res = _mcp_rpc(
            handler,
            "tools/call",
            Dict("name" => "get_dash_component", "arguments" => Dict("component_id" => "metric-dd", "property" => "value")),
        )
        sc = comp_res[:result][:structuredContent]
        @test sc[:component_id] == "metric-dd"
        @test sc[:component_type] == "Dropdown"
        @test sc[:label] == ["Select metric"]
        @test sc[:properties][:value][:initial_value] == "rev"
        @test !haskey(sc[:properties], :options)
        @test !isempty(sc[:properties][:value][:input_to_tool])

        # Query missing component gives helpful error hint
        miss_res = _mcp_rpc(
            handler,
            "tools/call",
            Dict("name" => "get_dash_component", "arguments" => Dict("component_id" => "nope")),
        )
        @test miss_res[:result][:isError] == true
        @test occursin("dash://components", miss_res[:result][:content][1][:text])

        # Tabular DataTable.data output appends a markdown table content item
        tbl_res = _mcp_rpc(
            handler,
            "tools/call",
            Dict("name" => "tbl_data", "arguments" => Dict("metric" => "cost")),
        )
        contents = tbl_res[:result][:content]
        @test length(contents) == 2
        @test occursin("*2 rows × 2 columns*", contents[2][:text])
        @test occursin("cost", contents[2][:text])
    end

    @testset "resources/list, resources/templates/list, resources/read (layout, components, pages, clientside)" begin
        Hooks.clear!()
        app = dash(use_pages = true, title = "Multi")
        register_page!(app, "/"; layout = html_div(id = "home-box", children = "Home"), title = "Home", description = "Main")
        register_page!(app, "/about"; layout = html_div(id = "about-box", children = "About"), title = "About", description = "Info")
        callback!(
            "function(v) { return v; }",
            app,
            Output("cs-out", "children"),
            Input("cs-in", "value"),
        )
        enable_mcp!(app)
        handler = make_handler(app)

        res_list = _mcp_rpc(handler, "resources/list")
        uris = [r[:uri] for r in res_list[:result][:resources]]
        @test "dash://layout" in uris
        @test "dash://components" in uris
        @test "dash://pages" in uris
        @test "dash://clientside-callbacks" in uris

        tmpl_list = _mcp_rpc(handler, "resources/templates/list")
        tmpls = tmpl_list[:result][:resourceTemplates]
        @test length(tmpls) == 1
        @test tmpls[1][:uriTemplate] == "dash://page-layout/{path}"

        # Read dash://layout
        layout_read = _mcp_rpc(handler, "resources/read", Dict("uri" => "dash://layout"))
        layout_json = JSON3.read(layout_read[:result][:contents][1][:text])
        @test layout_json[:type] == "Div"

        # Read dash://components
        comps_read = _mcp_rpc(handler, "resources/read", Dict("uri" => "dash://components"))
        comps = JSON3.read(comps_read[:result][:contents][1][:text])
        comp_ids = [c[:id] for c in comps]
        @test "_pages_location" in comp_ids
        @test "_pages_content" in comp_ids

        # Read dash://pages
        pages_read = _mcp_rpc(handler, "resources/read", Dict("uri" => "dash://pages"))
        pages = JSON3.read(pages_read[:result][:contents][1][:text])
        @test length(pages) == 2
        @test any(p -> p[:path] == "/about" && p[:title] == "About", pages)

        # Read dash://page-layout/about
        page_layout_read = _mcp_rpc(handler, "resources/read", Dict("uri" => "dash://page-layout/about"))
        about_json = JSON3.read(page_layout_read[:result][:contents][1][:text])
        @test about_json[:props][:id] == "about-box"

        # Read dash://clientside-callbacks
        cs_read = _mcp_rpc(handler, "resources/read", Dict("uri" => "dash://clientside-callbacks"))
        cs_json = JSON3.read(cs_read[:result][:contents][1][:text])
        @test any(cb -> cb[:outputs][1][:component_id] == "cs-out", cs_json[:callbacks])

        # Unknown resource URI returns error
        bad_uri = _mcp_rpc(handler, "resources/read", Dict("uri" => "dash://nope"))
        @test haskey(bad_uri, :error)
    end

    @testset "Callbacks on Pages are listed as tools" begin
        # The live layout of a Pages app is only the shell, so page components are found through
        # `validation_layout`, or the registered pages when `suppress_callback_exceptions` skips it.
        for suppress in (false, true)
            Hooks.clear!()
            Hooks.layout() do layout
                html_div([layout, dcc_input(id = "hook-input", value = "h")])
            end
            app = dash(use_pages = true, suppress_callback_exceptions = suppress)
            app.layout = () -> html_div([dcc_input(id = "shell-input", value = "s"), page_container()])
            register_page!(app, "/"; title = "Form", layout = html_div([
                html_label("Your name", htmlFor = "name"),
                dcc_input(id = "name", value = "Ada"),
                html_div(id = "greeting"),
            ]))
            register_page!(app, "/items"; title = "Items", layout = () -> html_div([
                html_div(id = (type = "row", index = 1)),
                html_div(id = (type = "row", index = 2)),
                html_div(id = "rows-out"),
            ]))
            greet(name) = "Hello $(name)"
            callback!(greet, app, Output("greeting", "children"), Input("name", "value"))
            shout(text) = uppercase(text)
            callback!(shout, app, Output("shell-out", "children"), Input("shell-input", "value"))
            from_hook(text) = text
            callback!(from_hook, app, Output("hook-out", "children"), Input("hook-input", "value"))
            fill_rows(name) = [name, name]
            callback!(fill_rows, app, Output((type = "row", index = ALL), "children"), Input("name", "value"))
            missing_input(x) = x
            callback!(missing_input, app, Output("rows-out", "children"), Input("not-on-any-page", "value"))

            enable_mcp!(app)
            handler = make_handler(app)
            tools = Dict(t[:name] => t for t in _mcp_rpc(handler, "tools/list")[:result][:tools])
            @test issubset(["greet", "shout", "from_hook", "fill_rows"], keys(tools))
            @test !haskey(tools, "missing_input")
            schema = tools["greet"][:inputSchema]
            @test schema[:properties][:name][:type] == "string"
            @test occursin("Your name", schema[:properties][:name][:description])

            comp = _mcp_rpc(handler, "tools/call", Dict("name" => "get_dash_component", "arguments" => Dict("component_id" => "name")))
            @test comp[:result][:isError] == false
            @test comp[:result][:structuredContent][:properties][:value][:initial_value] == "Ada"

            # One output per component, although several layouts are searched
            rows = _mcp_rpc(handler, "tools/call", Dict("name" => "fill_rows", "arguments" => Dict("name" => "x")))
            @test rows[:result][:isError] == false
            @test length(rows[:result][:structuredContent][:response]) == 2
        end
        Hooks.clear!()
    end

    @testset "validation_layout adds to the live layout without duplicating it" begin
        Hooks.clear!()
        app = dash()
        calls = Ref(0)
        rows() = [html_div(id = (type = "row", index = i)) for i in 1:2]
        app.layout = () -> html_div([dcc_input(id = "live", value = "live $(calls[] += 1)"); rows()])
        app.validation_layout = html_div([dcc_input(id = "live", value = "stale"); dcc_input(id = "later", value = "l"); rows()])
        use_later(x) = x
        callback!(use_later, app, Output("later-out", "children"), Input("later", "value"))
        fill(x) = [x, x]
        callback!(fill, app, Output((type = "row", index = ALL), "children"), Input("live", "value"))
        enable_mcp!(app)
        handler = make_handler(app)
        @test "use_later" in [t[:name] for t in _mcp_rpc(handler, "tools/list")[:result][:tools]]
        comp = _mcp_rpc(handler, "tools/call", Dict("name" => "get_dash_component", "arguments" => Dict("component_id" => "live")))
        @test startswith(comp[:result][:structuredContent][:properties][:value][:initial_value], "live ")
        res = _mcp_rpc(handler, "tools/call", Dict("name" => "fill", "arguments" => Dict("x" => "x")))
        @test res[:result][:isError] == false
        @test length(res[:result][:structuredContent][:response]) == 2
    end

    @testset "configure_mcp!, mcp_tool! opt-in/opt-out, plain function tools, custom path & prompts" begin
        Hooks.clear!()
        app = dash(url_base_pathname = "/sub/")
        app.layout = html_div([
            dcc_input(id = "a", value = "1"),
            html_div(id = "out-a"),
            html_div(id = "out-b"),
        ])
        callback!(app, Output("out-a", "children"), Input("a", "value")) do x
            "A:$(x)"
        end
        callback!(app, Output("out-b", "children"), Input("a", "value")) do x
            "B:$(x)"
        end

        enable_mcp!(
            app;
            path = "/ai_mcp",
            include_layout = false,
            include_callbacks = false,
        )
        # Opt in only out-a with custom name & description
        mcp_tool!(app, Output("out-a", "children"); enabled = true, name = "run_a", description = "Computes A")

        # Register a plain Julia function tool
        mcp_tool!(app, "add_numbers"; description = "Add two integers") do x::Int, y::Int
            x + y
        end

        # Register an MCP prompt
        mcp_prompt!(
            app,
            "summarize_metric";
            description = "Summarize a dashboard metric",
            arguments = [Dict("name" => "metric", "required" => true)],
        ) do metric
            "Please analyze the $(metric) trend."
        end

        handler = make_handler(app)

        # initialize advertises prompts capability when prompts are registered
        init_res = _mcp_rpc(handler, "initialize"; path = "/sub/ai_mcp")
        @test init_res[:result][:capabilities][:prompts][:listChanged] == true

        # Only opted-in callback + plain function tool appear; get_dash_component excluded
        tools = _mcp_rpc(handler, "tools/list"; path = "/sub/ai_mcp")[:result][:tools]
        names = [t[:name] for t in tools]
        @test names == ["run_a", "add_numbers"]
        @test tools[1][:description] == "Computes A"

        # Layout resources excluded when include_layout = false
        resources = _mcp_rpc(handler, "resources/list"; path = "/sub/ai_mcp")[:result][:resources]
        @test isempty(resources)

        # Call plain function tool
        add_res = _mcp_rpc(
            handler,
            "tools/call",
            Dict("name" => "add_numbers", "arguments" => Dict("x" => 17, "y" => 25));
            path = "/sub/ai_mcp",
        )
        @test add_res[:result][:structuredContent][:result] == 42

        # Call opted-in callback tool
        a_res = _mcp_rpc(
            handler,
            "tools/call",
            Dict("name" => "run_a", "arguments" => Dict("x" => "hi"));
            path = "/sub/ai_mcp",
        )
        @test a_res[:result][:structuredContent][:response][Symbol("out-a")][:children] == "A:hi"

        # prompts/list and prompts/get
        prompts = _mcp_rpc(handler, "prompts/list"; path = "/sub/ai_mcp")[:result][:prompts]
        @test length(prompts) == 1
        @test prompts[1][:name] == "summarize_metric"

        prompt_res = _mcp_rpc(
            handler,
            "prompts/get",
            Dict("name" => "summarize_metric", "arguments" => Dict("metric" => "ARR"));
            path = "/sub/ai_mcp",
        )
        @test prompt_res[:result][:messages][1][:role] == "user"
        @test prompt_res[:result][:messages][1][:content][:text] == "Please analyze the ARR trend."
    end

    @testset "Background callback tasks/* and BackgroundTaskTools" begin
        Hooks.clear!()
        app = dash()
        app.layout = html_div([
            dcc_input(id = "bg-in", value = "42"),
            html_div(id = "bg-out"),
        ])
        function slow_compute(x)
            sleep(0.05)
            return "computed:$(x)"
        end
        callback!(slow_compute, app, Output("bg-out", "children"), Input("bg-in", "value"); background = true)
        enable_mcp!(app)
        handler = make_handler(app)

        # Background task tools are advertised
        tools = _mcp_rpc(handler, "tools/list")[:result][:tools]
        names = [t[:name] for t in tools]
        @test "slow_compute" in names
        @test "get_background_task_result" in names
        @test "cancel_background_task" in names

        # Calling with `task` parameter returns CreateTaskResult
        create_res = _mcp_rpc(
            handler,
            "tools/call",
            Dict(
                "name" => "slow_compute",
                "arguments" => Dict("x" => "99"),
                "task" => Dict("ttl" => 60000),
            ),
        )
        task_id = create_res[:result][:task][:taskId]
        @test create_res[:result][:task][:status] == "working"

        # Poll tasks/get until completed
        status = "working"
        for _ in 1:40
            st = _mcp_rpc(handler, "tasks/get", Dict("taskId" => task_id))
            status = st[:result][:status]
            status == "completed" && break
            sleep(0.02)
        end
        @test status == "completed"

        # Retrieve tasks/result
        final_res = _mcp_rpc(handler, "tasks/result", Dict("taskId" => task_id))
        @test final_res[:result][:structuredContent][:response][Symbol("bg-out")][:children] == "computed:99"

        # Calling without `task` parameter returns wrapped CallToolResult with taskId
        wrapped = _mcp_rpc(
            handler,
            "tools/call",
            Dict("name" => "slow_compute", "arguments" => Dict("x" => "77")),
        )
        wrapped_payload = JSON3.read(wrapped[:result][:content][1][:text])
        tid2 = wrapped_payload[:taskId]
        @test !isempty(tid2)

        # Tampered taskId is rejected
        tampered = _mcp_rpc(handler, "tasks/get", Dict("taskId" => tid2 * "tampered"))
        @test haskey(tampered, :error)

        # Cancel a running task via tasks/cancel
        cancel_res = _mcp_rpc(handler, "tasks/cancel", Dict("taskId" => tid2))
        @test cancel_res[:result][:status] == "cancelled"
    end

    @testset "Pattern-matching callbacks (ALL and MATCH) & cache_by" begin
        Hooks.clear!()
        app = dash()
        app.layout = html_div([
            dcc_input(id = (type = "item", index = 1), value = "a"),
            dcc_input(id = (type = "item", index = 2), value = "b"),
            html_div(id = (type = "echo", index = 1)),
            html_div(id = (type = "echo", index = 2)),
            html_div(id = "all-summary"),
        ])

        function summarize_items(vals)
            return join([string(v) for v in vals], ",")
        end
        callback!(
            summarize_items,
            app,
            Output("all-summary", "children"),
            Input((type = "item", index = ALL), "value"),
        )

        function echo_item(val)
            return "echo:$(val)"
        end
        callback!(
            echo_item,
            app,
            Output((type = "echo", index = MATCH), "children"),
            Input((type = "item", index = MATCH), "value"),
        )

        user_ref = Ref("alice")
        enable_mcp!(app; cache_by = () -> user_ref[], cache_maxsize = 2)
        handler = make_handler(app)

        tools = _mcp_rpc(handler, "tools/list")[:result][:tools]
        all_tool = first(t for t in tools if t[:name] == "summarize_items")
        @test all_tool[:inputSchema][:properties][:vals][:type] == "array"

        match_tool = first(t for t in tools if t[:name] == "echo_item")
        @test match_tool[:inputSchema][:properties][:val][:type] == "object"

        all_res = _mcp_rpc(
            handler,
            "tools/call",
            Dict(
                "name" => "summarize_items",
                "arguments" => Dict(
                    "vals" => [
                        Dict("id" => Dict("type" => "item", "index" => 1), "property" => "value", "value" => "x"),
                        Dict("id" => Dict("type" => "item", "index" => 2), "property" => "value", "value" => "y"),
                    ],
                ),
            ),
        )
        @test all_res[:result][:structuredContent][:response][Symbol("all-summary")][:children] == "x,y"

        match_res = _mcp_rpc(
            handler,
            "tools/call",
            Dict(
                "name" => "echo_item",
                "arguments" => Dict(
                    "val" => Dict("id" => Dict("type" => "item", "index" => 2), "property" => "value", "value" => "z"),
                ),
            ),
        )
        @test match_res[:result][:structuredContent][:response][Symbol("{\"index\":2,\"type\":\"echo\"}")][:children] == "echo:z"

        # LRU cache_by eviction keeps at most cache_maxsize entries
        mcp_state = Dash._get_mcp_state(app)
        user_ref[] = "bob"
        _mcp_rpc(handler, "tools/list")
        user_ref[] = "carol"
        _mcp_rpc(handler, "tools/list")
        @test length(mcp_state.callback_maps) == 2
    end

    @testset "Origin check (DNS rebinding)" begin
        Hooks.clear!()
        app = dash()
        app.layout = html_div(id = "out")
        enable_mcp!(app)
        handler = make_handler(app)
        function status(origin; host = "127.0.0.1:8050", method = "POST")
            headers = ["Content-Type" => "application/json", "Host" => host]
            isnothing(origin) || push!(headers, "Origin" => origin)
            body = JSON3.write((jsonrpc = "2.0", id = 1, method = "tools/list"))
            return HttpHelpers.handle(handler, HTTP.Request(method, "/_mcp", headers, body)).status
        end

        @test status(nothing) == 200
        for origin in ["http://localhost:6274", "http://127.0.0.1:8050", "https://localhost", "http://[::1]:3000", "HTTP://LOCALHOST:1"]
            @test status(origin) == 200
        end
        for origin in ["http://evil.example", "http://localhost.evil.example", "http://127.0.0.1.evil.example:80", "null"]
            @test status(origin) == 403
        end
        @test status("http://evil.example"; method = "GET") == 403
        # After rebinding, Origin and Host agree; that must not be enough.
        @test status("http://evil.example:8050"; host = "evil.example:8050") == 403

        configure_mcp!(app; allowed_origins = ["https://Tools.example.com"])
        @test status("https://tools.example.com") == 200
        @test status("https://tools.example.com:444") == 403
        enable_mcp!(app; allowed_origins = ["*"])
        @test status("http://evil.example") == 200
    end

    Hooks.clear!()
end
