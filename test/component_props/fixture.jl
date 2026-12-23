# Julia side of the test component package in `package/`.
using Dash
using Dash: Component, DashBase

const FIXTURE_PATH = joinpath(@__DIR__, "package")

fixture_package(path = FIXTURE_PATH) = DashBase.ResourcePkg("nested_props_fixture", path,
    [DashBase.Resource(relative_package_path = "nested_props_fixture.js")]; version = "1.0.0")

panel(; kwargs...) = Component("panel", "Panel", "nested_props_fixture",
    [:id, :children, :icon, :loader, :items, :options, :slots], Symbol[]; kwargs...)
group(children) = Component("group", "Group", "nested_props_fixture", [:children], Symbol[]; children = children)
