# The callback system, mostly through the /callbacks page.

@testset "callbacks" begin
    @testset "shell" begin
        s, r = callback("theme-link.href"; inputs = Dict("theme-select.value" => "https://example.com/x.css"))
        @test s == 200 && resp(r, "theme-link", "href") == "https://example.com/x.css"
        s, r = callback("theme-link.href"; inputs = Dict("theme-select.value" => nothing))
        @test occursin("bootstrap", resp(r, "theme-link", "href"))


        s, r = callback("..session-visits.data...session-visits-display.children..";
                        inputs = Dict("url.pathname" => "/"), state = Dict("session-visits.data" => 4))
        @test resp(r, "session-visits", "data") == 5
        @test resp(r, "session-visits-display", "children") == "5"

        clientside = find_dep("doc-title-sink.data")
        @test clientside[:clientside_function][:function_name] == "data"
    end

    @testset "basic and multi output" begin
        s, r = callback("cb-basic-output.children"; inputs = Dict("cb-basic-input.value" => "abc"))
        @test resp(r, "cb-basic-output", "children") == "You typed: abc"

        out = "..cb-multi-result.children...cb-multi-expr.children.."
        for (op, expected) in [("add", "7"), ("multiply", "12"), ("power", "81")]
            s, r = callback(out; inputs = Dict("cb-multi-op.value" => op, "cb-multi-a.value" => 3, "cb-multi-b.value" => 4))
            @test resp(r, "cb-multi-result", "children") == expected
        end
    end

    @testset "State" begin
        s, r = callback("cb-state-output.children"; inputs = Dict("cb-state-submit.n_clicks" => 2),
                        state = Dict("cb-state-input.value" => "hello"))
        @test occursin("Submitted #2: hello", tree_text(resp(r, "cb-state-output", "children")))
    end

    @testset "chained" begin
        s, r = callback("cb-chain-city.options"; inputs = Dict("cb-chain-country.value" => "Japan"))
        opts = resp(r, "cb-chain-city", "options")
        @test [o[:value] for o in opts] == ["Tokyo", "Osaka", "Kyoto"]
        s, r = callback("cb-chain-city.value"; inputs = Dict("cb-chain-city.options" => opts))
        @test resp(r, "cb-chain-city", "value") == "Tokyo"
        s, r = callback("cb-chain-output.children"; inputs = Dict("cb-chain-country.value" => "Japan",
                                                                 "cb-chain-city.value" => "Kyoto"))
        @test resp(r, "cb-chain-output", "children") == "Kyoto is a city in Japan"
    end

    @testset "PreventUpdate and no_update" begin
        out = "..cb-prevent-even.children...cb-prevent-always.children.."
        s, r = callback(out; inputs = Dict("cb-prevent-input.value" => 4))
        @test resp(r, "cb-prevent-even", "children") == "4"
        @test resp(r, "cb-prevent-always", "children") == "4"
        s, r = callback(out; inputs = Dict("cb-prevent-input.value" => 5))
        @test !haskey(r, Symbol("cb-prevent-even"))           # no_update: key omitted
        @test resp(r, "cb-prevent-always", "children") == "5"
        s, r = callback(out; inputs = Dict("cb-prevent-input.value" => -1))
        @test s == 204                                         # PreventUpdate
    end

    @testset "callback_context" begin
        out = "..cb-ctx-output.children...cb-ctx-last.children.."
        s, r = callback(out; inputs = Dict("cb-ctx-a.n_clicks" => 0, "cb-ctx-b.n_clicks" => 3, "cb-ctx-c.n_clicks" => 0),
                        state = Dict("cb-ctx-state.value" => "st"), changed = ["cb-ctx-b.n_clicks"])
        @test resp(r, "cb-ctx-last", "children") == "cb-ctx-b.n_clicks"
        info = JSON3.read(resp(r, "cb-ctx-output", "children"))
        @test info[:triggered][1][:prop_id] == "cb-ctx-b.n_clicks"
        @test info[:triggered][1][:value] == 3
        @test info[:inputs][Symbol("cb-ctx-b.n_clicks")] == 3
        @test info[:states][Symbol("cb-ctx-state.value")] == "st"
        @test info[:args][:state] == "st"
        s, r = callback(out; inputs = Dict("cb-ctx-a.n_clicks" => 0), changed = String[])
        @test occursin("initial", resp(r, "cb-ctx-last", "children"))
    end

    @testset "prevent_initial_call flag" begin
        @test find_dep("cb-pic-output.children")[:prevent_initial_call] == true
        @test find_dep("cb-basic-output.children")[:prevent_initial_call] == false
    end

    @testset "circular" begin
        out = "..cb-circ-slider.value...cb-circ-input.value.."
        s, r = callback(out; inputs = Dict("cb-circ-slider.value" => 10, "cb-circ-input.value" => 70),
                        changed = ["cb-circ-input.value"])
        @test resp(r, "cb-circ-slider", "value") == 70
        s, r = callback(out; inputs = Dict("cb-circ-slider.value" => 10, "cb-circ-input.value" => 70),
                        changed = ["cb-circ-slider.value"])
        @test resp(r, "cb-circ-input", "value") == 10
    end

    @testset "pattern matching" begin
        item(i, v) = (id = Dict("type" => "cb-item-input", "index" => i), property = "value", value = v)
        remove(i, n) = (id = Dict("type" => "cb-item-remove", "index" => i), property = "n_clicks", value = n)

        # ALL
        dep = find_dep_containing("cb-pm-summary")
        s, r = callback(dep[:output]; wild_inputs = Dict(1 => [item(1, "a"), item(2, "bc")]))
        @test resp(r, "cb-pm-summary", "children") == "2 item(s): a | bc"

        # MATCH
        dep = find_dep_containing("cb-item-upper")
        s, r = callback(dep[:output]; wild_inputs = Dict(1 => item(2, "hey")),
                        outputs = (id = Dict("type" => "cb-item-upper", "index" => 2), property = "children"))
        @test s == 200
        @test only(keys(r)) == Symbol("{\"index\":2,\"type\":\"cb-item-upper\"}")
        @test only(values(r))[:children] == "HEY"

        # MATCH + ALLSMALLER
        dep = find_dep_containing("cb-item-cumulative")
        s, r = callback(dep[:output]; wild_inputs = Dict(1 => item(3, "xyz"), 2 => [item(1, "ab"), item(2, "cde")]),
                        outputs = (id = Dict("type" => "cb-item-cumulative", "index" => 3), property = "children"))
        @test only(values(r))[:children] == "chars so far: 8"

        # add / remove through ALL inputs + State(children)
        dep = find_dep("cb-pm-container.children")
        children = as_json([DashApp.cb_item(1), DashApp.cb_item(2)])
        s, r = callback(dep[:output]; inputs = Dict("cb-pm-add.n_clicks" => 1),
                        wild_inputs = Dict(2 => [remove(1, 0), remove(2, 0)]),
                        state = Dict("cb-pm-container.children" => children), changed = ["cb-pm-add.n_clicks"])
        new_children = resp(r, "cb-pm-container", "children")
        @test length(new_children) == 3
        @test new_children[3][:props][:id][:index] == 3

        removed_id = prop_id(Dict("type" => "cb-item-remove", "index" => 1), "n_clicks")
        s, r = callback(dep[:output]; inputs = Dict("cb-pm-add.n_clicks" => 1),
                        wild_inputs = Dict(2 => [remove(1, 1), remove(2, 0), remove(3, 0)]),
                        state = Dict("cb-pm-container.children" => new_children), changed = [removed_id])
        remaining = resp(r, "cb-pm-container", "children")
        @test [c[:props][:id][:index] for c in remaining] == [2, 3]
    end

    @testset "clientside registrations" begin
        dep = find_dep("..cb-cs-reversed.children...cb-cs-length.children..")
        @test dep[:clientside_function][:namespace] == "callbacks"
        @test dep[:clientside_function][:function_name] == "reverse_and_length"
        dep = find_dep("pi-cs-graph.figure")
        @test dep[:clientside_function][:namespace] == "figures"
        @test [dep_key(s) for s in dep[:state]] == ["pi-cs-graph.figure"]
        @test startswith(find_dep("cb-cs-triggered.children")[:clientside_function][:namespace], "_dashprivate_")
    end

    @testset "interval and stores" begin
        s, r = callback("cb-interval-count.children"; inputs = Dict("cb-interval.n_intervals" => 7))
        @test resp(r, "cb-interval-count", "children") == "7"
        s, r = callback("cb-interval.disabled"; inputs = Dict("cb-interval-paused.value" => true))
        @test resp(r, "cb-interval", "disabled") == true

        out = "..cb-store-memory.data...cb-store-session.data...cb-store-local.data.."
        s, r = callback(out; inputs = Dict("cb-store-save.n_clicks" => 1), state = Dict("cb-store-input.value" => "v"))
        @test resp(r, "cb-store-memory", "data")[:value] == "v"
        @test resp(r, "cb-store-local", "data")[:count] == 1
        s, r = callback("cb-store-local.clear_data"; inputs = Dict("cb-store-clear.n_clicks" => 1))
        @test resp(r, "cb-store-local", "clear_data") == true
    end

    @testset "return value serialization: $label" for (key, label, make) in DashApp.CB_VALUE_TYPES
        s, r = callback("cb-types-store.data"; inputs = Dict("cb-types-select.value" => key))
        @test s == 200
        data = resp(r, "cb-types-store", "data")
        @test data[:julia_type] == label
        # Round trip: the browser sees exactly what JSON3 writes for the Julia value.
        @test JSON3.write(data[:value]) == JSON3.write(JSON3.read(JSON3.write(make())))
    end

    @testset "components as output" begin
        s, r = callback("cb-components-output.children"; inputs = Dict("cb-components-n.value" => 4))
        cards = resp(r, "cb-components-output", "children")
        @test length(cards) == 4
        @test cards[1][:type] == "Card"
        @test cards[1][:namespace] == "dash_bootstrap_components"
        @test cards[4][:props][:id] == "cb-dynamic-card-4"
    end

    @testset "errors and navigation" begin
        s, _ = callback("cb-error-output.children"; inputs = Dict("cb-error-btn.n_clicks" => 1))
        @test s == 500
        s, r = callback("cb-nav-location.pathname"; inputs = Dict("cb-nav-btn.n_clicks" => 1))
        @test resp(r, "cb-nav-location", "pathname") == "/plots/basic"
        # The server must keep working after an exception.
        s, r = callback("cb-basic-output.children"; inputs = Dict("cb-basic-input.value" => "still alive"))
        @test resp(r, "cb-basic-output", "children") == "You typed: still alive"
    end

    @testset "n_clicks_timestamp" begin
        s, r = callback("cb-ts-output.children"; inputs = Dict("cb-ts-a.n_clicks_timestamp" => 2000,
                                                              "cb-ts-b.n_clicks_timestamp" => 1000))
        @test startswith(resp(r, "cb-ts-output", "children"), "First")
    end
end
