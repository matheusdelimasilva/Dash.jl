using Test, Dash
using Dash: HTTP, JSON3, DashBase, Component

# runtests.jl loads this file into a bare module, which has no `include` of its own.
Base.include(@__MODULE__, joinpath(@__DIR__, "component_props", "fixture.jl"))

function registry_with(pkgs...)
    main = DashBase.main_registry()
    registry = DashBase.ResourcesRegistry(dash_dependency = main.dash_dependency, dash_renderer = main.dash_renderer)
    foreach(p -> DashBase.register_package!(registry, p), values(main.components))
    delete!(registry.components, "nested_props_fixture")
    foreach(p -> DashBase.register_package!(registry, p), pkgs)
    return registry
end

function page_config(handler)
    html = String(handler(HTTP.Request("GET", "/")).body)
    return JSON3.read(match(r"<script id=\"_dash-config\"[^>]*>(.*?)</script>"s, html)[1])
end

function package_with(metadata)
    dir = mktempdir()
    write(joinpath(dir, "dash-metadata.json"), metadata)
    return fixture_package(dir)
end

@testset "page config lists component props per registry" begin
    app = dash()
    app.layout = html_div()
    with_fixture = page_config(Dash.make_handler(app, registry_with(fixture_package())))
    @test "icon" in with_fixture.children_props.nested_props_fixture.Panel
    @test with_fixture.children_props.dash_core_components.Tab == ["label"]

    without = page_config(Dash.make_handler(app, registry_with()))
    @test !haskey(without.children_props, :nested_props_fixture)
    @test without.children_props.dash_core_components.Tab == ["label"]

    # Packages that ship no metadata keep working.
    @test !haskey(page_config(Dash.make_handler(app, registry_with(fixture_package(mktempdir())))).children_props, :nested_props_fixture)
    # The metadata file is not public.
    handler = Dash.make_handler(app, registry_with(fixture_package()))
    @test handler(HTTP.Request("GET", "/_dash-component-suites/nested_props_fixture/nested_props_fixture.js")).status == 200
    @test handler(HTTP.Request("GET", "/_dash-component-suites/nested_props_fixture/dash-metadata.json")).status == 404
end

@testset "package metadata: $reason" for (reason, metadata) in [
        "not valid JSON" => "{",
        "expected a JSON object" => "[]",
        "schema_version is missing" => "{}",
        "schema_version is 2" => """{"schema_version": 2, "namespace": "nested_props_fixture"}""",
        "describes the namespace `other`" => """{"schema_version": 1, "namespace": "other"}""",
        "children_props must be an object" => """{"schema_version": 1, "namespace": "nested_props_fixture", "children_props": []}""",
        "children_props.Panel must be an array" => """{"schema_version": 1, "namespace": "nested_props_fixture", "children_props": {"Panel": "icon"}}""",
        "invalid path \"items[.label\"" => """{"schema_version": 1, "namespace": "nested_props_fixture", "children_props": {"Panel": ["items[.label"]}}""",
    ]
    err = try
        Dash.package_children_props(package_with(metadata))
        nothing
    catch e
        sprint(showerror, e)
    end
    @test !isnothing(err) && occursin(reason, err) && occursin("`nested_props_fixture`", err)
end

@testset "metadata is read again when the file changes" begin
    pkg = package_with("""{"schema_version": 1, "namespace": "nested_props_fixture", "children_props": {"Panel": ["icon"]}}""")
    @test Dash.package_children_props(pkg)["Panel"] == ["icon"]
    @test Dash.package_children_props(pkg) === Dash.package_children_props(pkg)
    file = joinpath(pkg.path, "dash-metadata.json")
    before = mtime(file)
    while mtime(file) == before
        sleep(0.01)
        write(file, """{"schema_version": 1, "namespace": "nested_props_fixture"}""")
    end
    @test isempty(Dash.package_children_props(pkg))
end

@testset "find_component" begin
    DashBase.register_package(fixture_package())
    try
        layout = html_div([
            "text",
            group(html_span(id = "in-group")),
            panel(id = "panel",
                icon = html_b(id = "in-prop"),
                loader = Dict("label" => html_b(id = "in-dict")),
                items = [(value = 1,), (value = 2, label = [html_b(id = "in-array"), "text"])],
                options = ["plain", (label = html_b(id = "in-option"),), Dict(:label => html_b(id = "in-symbol-dict"))],
                slots = (left = remount(html_b(id = "in-remounted")),),
            ),
            dcc_tabs([dcc_tab(label = html_b(id = "in-tab"))]),
            html_i(id = (type = "row", index = 1)),
            dcc_store(id = "store", data = [html_b(id = "in-data")]),
        ])
        for id in ("in-group", "panel", "in-prop", "in-dict", "in-array", "in-option", "in-symbol-dict", "in-remounted", "in-tab")
            comp = find_component(layout, id)
            @test comp isa Component && comp.id == id
        end
        @test find_component(layout, (index = 1, type = "row")) === find_component(layout, Dict("type" => "row", "index" => 1))
        @test find_component(layout, (index = 1, type = "row")) isa Component
        @test isnothing(find_component(layout, "absent"))
        # Data is not part of the layout.
        @test isnothing(find_component(layout, "in-data"))
        @test find_component([html_p(id = "a"), html_p(id = "b")], "b").id == "b"
    finally
        delete!(DashBase.main_registry().components, "nested_props_fixture")
    end
end

@testset "startup checks see components in props" begin
    registry = registry_with(fixture_package())
    app = dash()
    app.layout = html_div([html_b(id = "same"), panel(icon = html_b(id = "same"))])
    @test_throws "Duplicate component id found in the initial layout: same" Dash.make_handler(app, registry; check_layout = true)
    app.layout = html_div([html_b(id = "a"), panel(icon = html_b(id = "b"))])
    @test Dash.make_handler(app, registry; check_layout = true) !== nothing

    pages = dash(use_pages = true)
    register_page!(pages, "home"; path = "/", layout = html_p("home"))
    pages.layout = panel(slots = (main = page_container(),))
    @test Dash.make_handler(pages, registry; check_layout = true) !== nothing
    missing_container = dash(use_pages = true)
    register_page!(missing_container, "home"; path = "/", layout = html_p("home"))
    missing_container.layout = panel(icon = html_b("no container"))
    @test_throws "`page_container()` not found in the layout." Dash.make_handler(missing_container, registry)
end
