using Test
using Dash, JSON3

@testset "Patch" begin
    ops(p) = JSON3.read(JSON3.write(p))
    p = Patch()
    p["title"]["text"] = "Hello"
    push!(p, "item")
    push!(p["data"], Dict("y" => [1, 2]))
    p["data"][1]["name"] = "first"
    p["data"][-1]["name"] = "last"
    p["n"] += 1
    p["n"] -= 2; p["n"] *= 3; p["n"] /= 4
    pushfirst!(p["l"], 0); append!(p["l"], [1, 2]); insert!(p["l"], 2, 9); remove!(p["l"], 9)
    merge!(p["s"], Dict("color" => "red")); merge!(p["s"]; width = 2)
    delete!(p, "x"); delete!(p["l"], 1); reverse!(p["l"]); empty!(p["l"])
    p[:sym][2] = html_div("hi", id = "d")
    j = ops(p)
    @test j.__dash_patch_update == "__dash_patch_update"
    o = j.operations
    @test o[1].operation == "Assign" && collect(o[1].location) == ["title", "text"] && o[1].params.value == "Hello"
    @test o[2].operation == "Append" && isempty(o[2].location) && o[2].params.value == "item"
    @test collect(o[4].location) == ["data", 0, "name"]
    @test collect(o[5].location) == ["data", -1, "name"]
    @test [x.operation for x in o[6:9]] == ["Add", "Sub", "Mul", "Div"]
    @test [x.operation for x in o[10:13]] == ["Prepend", "Extend", "Insert", "Remove"]
    @test o[12].params.index == 1 && collect(o[11].params.value) == [1, 2]
    @test o[14].operation == "Merge" && o[15].params.value.width == 2
    @test [x.operation for x in o[16:19]] == ["Delete", "Delete", "Reverse", "Clear"]
    @test collect(o[17].location) == ["l", 0]
    @test collect(o[20].location) == ["sym", 1]
    @test o[20].params.value.props.id == "d"
    @test o[6].params.value == 1
    @test Dash.DashBase.to_dash(p) === p
    @test_throws ArgumentError p[0]
    @test_throws ArgumentError iterate(p)
    q = Patch(); q += 5
    @test q isa Patch && ops(q).operations[1].operation == "Add"
end
