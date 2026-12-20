# Static checks on the app definition: pages, layouts and callback wiring.

@testset "structure" begin
    @testset "pages" begin
        paths = [p.path for p in PAGES]
        @test allunique(paths)
        @test "/" in paths
        for expected in ["/plots/basic", "/plots/scientific", "/plots/maps", "/plots/interactive", "/plots/formats",
                         "/callbacks", "/core", "/table", "/bootstrap", "/html"]
            @test expected in paths
        end
        @test all(p -> startswith(p.path, "/"), PAGES)
    end

    shell = as_json(DashApp.app_shell())
    shell_ids = string_ids(shell)
    @test allunique(shell_ids)
    @test "url" in shell_ids && "page-content" in shell_ids

    page_ids = Dict{String,Vector{String}}()
    @testset "page layout $(p.path)" for p in PAGES
        tree = as_json(p.layout(Dict{String,String}()))
        ids = string_ids(tree)
        page_ids[p.path] = ids
        # The renderer refuses duplicate ids in the rendered tree (shell + page).
        dupes = [id for id in unique(ids) if count(==(id), ids) > 1]
        @test isempty(dupes)
        @test isempty(intersect(ids, shell_ids))
        @test !isempty(walk_nodes(tree))
    end

    @testset "ids are unique across pages" begin
        all_ids = reduce(vcat, values(page_ids))
        dupes = [id for id in unique(all_ids) if count(==(id), all_ids) > 1]
        @test isempty(dupes)
    end

    @testset "every callback dependency exists in some layout" begin
        known = Set(vcat(shell_ids, reduce(vcat, values(page_ids))))
        missing_ids = String[]
        for dep in DEPS
            for d in vcat(split_outputs(dep[:output]), dep[:inputs], dep[:state])
                id = d[:id]
                id isa AbstractString || continue           # pattern-matching id
                startswith(id, "{") && continue
                id in known || push!(missing_ids, "$(id).$(d[:property])")
            end
        end
        @test isempty(missing_ids)
    end

    @testset "callbacks registered" begin
        @test length(DEPS) == length(APP.callbacks)
        @test length(DEPS) >= 80
        clientside = filter(d -> !isnothing(get(d, :clientside_function, nothing)), DEPS)
        @test length(clientside) >= 5
        @test any(d -> d[:prevent_initial_call] == true, DEPS)
        @test any(d -> occursin("[\"MATCH\"]", d[:output]), DEPS)
        @test any(d -> any(i -> occursin("ALLSMALLER", JSON3.write(i[:id])), d[:inputs]), DEPS)
    end

    @testset "helpers" begin
        @test DashApp.parse_query("?a=1&b=hello%20world&c=x+y&flag") ==
              Dict("a" => "1", "b" => "hello world", "c" => "x y", "flag" => "")
        @test DashApp.parse_query("") == Dict{String,String}()
        @test DashApp.parse_query(nothing) == Dict{String,String}()
        @test DashApp.unescape_uri("%C3%A9t%C3%A9") == "été"
        @test DashApp.find_page("/plots/basic/").path == "/plots/basic"
        @test DashApp.find_page("/").path == "/"
        @test DashApp.find_page("").path == "/"
        @test isnothing(DashApp.find_page("/nope"))
        @test DashApp.nav_id("/plots/basic") == "plots-basic"
        rows = [Dict("units" => 10, "region" => "North"), Dict("units" => 300, "region" => "South"),
                Dict("units" => 500, "region" => "Northwest")]
        @test length(DashApp.dt_filter(rows, "{units} s> 100")) == 2
        @test length(DashApp.dt_filter(rows, "{units} >= 300 && {region} icontains north")) == 1
        @test length(DashApp.dt_filter(rows, "{region} contains North")) == 2
        @test length(DashApp.dt_filter(rows, "{region} = South")) == 1
        @test length(DashApp.dt_filter(rows, "")) == 3
    end
end
