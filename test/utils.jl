using Test
using Dash: interpolate_string, build_fingerprint, parse_fingerprint_path
@testset "interpolate_string" begin
    test_str = """
    {%head%}
    blah blah blah blah blah blah blah blah blah blah
    {%middle%}
    da da da da da da da da da da da da da {%da%} da
    end
    """
    inter = interpolate_string(test_str, head="hd", middle = :mmmm, da = 10)
    @test inter == """
    hd
    blah blah blah blah blah blah blah blah blah blah
    mmmm
    da da da da da da da da da da da da da 10 da
    end
    """
end

@testset "fingerprint" begin
    test_url = "/test/test_test/file.js"
    fp = build_fingerprint(test_url, "1.3.4", 3112231)
    @test fp == "/test/test_test/file.v1_3_4m3112231.js"

    (origin, is_fp) = parse_fingerprint_path(fp)
    @test is_fp
    @test origin == test_url


    test_url = "/test/test_test/file.2.3.js"
    fp = build_fingerprint(test_url, "1.3.4", 3112231)
    @test fp == "/test/test_test/file.v1_3_4m3112231.2.3.js"

    (origin, is_fp) = parse_fingerprint_path(fp)
    @test is_fp
    @test origin == test_url

    (origin, is_fp) = parse_fingerprint_path(test_url)
    @test !is_fp
    @test origin == test_url
end
@testset "parse_includes" begin
    files = Dash.parse_includes(joinpath("hot_reload", "app.jl"))
    for f in ["app.jl", "file1.jl", "file2.jl", "file3.jl", "file4.jl"]
        @test abspath(joinpath("hot_reload", f)) in files
    end
end

@testset "NaN and Inf become null" begin
    @test Dash.dash_json((x = [1.5, NaN, Inf, -Inf, -2.0], y = NaN32)) == """{"x":[1.5,null,null,null,-2.0],"y":null}"""
    @test Dash.dash_json(Any[big"NaN", big"-Inf", 1]) == "[null,null,1]"
    @test Dash.dash_json(NaN) == "null"
    # Text is left alone, including escaped quotes and a trailing backslash.
    text = ["NaN", "-Infinity", "a \"NaN\" b", "Inf\\", "é Infinity"]
    @test Dash.JSON3.read(Dash.dash_json(Any[text, NaN])) == Any[text, nothing]
    @test Dash.dash_json(Dict("NaN" => NaN)) == """{"NaN":null}"""
    @test Dash.dash_json((a = 1, b = "x")) == Dash.JSON3.write((a = 1, b = "x"))

    app = dash()
    app.layout = html_div([dcc_graph(id = "g", figure = (data = [(y = [1.0, NaN],)],)), dcc_input(id = "i")])
    callback!(app, Output("g", "figure"), Input("i", "value")) do _
        (data = [(y = [NaN, 2.0, Inf], name = "NaN")],)
    end
    handler = make_handler(app)
    layout = Dash.HttpHelpers.handle(handler, Dash.HTTP.Request("GET", "/_dash-layout"))
    @test layout.status == 200
    @test Dash.JSON3.read(String(layout.body)).props.children[1].props.figure.data[1].y == [1.0, nothing]
    body = """{"output":"g.figure","outputs":{"id":"g","property":"figure"},"changedPropIds":["i.value"],
        "inputs":[{"id":"i","property":"value","value":1}]}"""
    resp = Dash.HttpHelpers.handle(handler, Dash.HTTP.Request("POST", "/_dash-update-component", [], body))
    @test resp.status == 200
    trace = Dash.JSON3.read(String(resp.body)).response.g.figure.data[1]
    @test trace.y == [nothing, 2.0, nothing]
    @test trace.name == "NaN"
end
