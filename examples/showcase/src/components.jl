# [dial-jl]
# The Julia side of components/showcase_components.js: which props exist, and which file to load.
const COMPONENT_DIR = joinpath(dirname(@__DIR__), "components")

component(name, tag, props; kwargs...) =
    DashBase.Component(tag, name, "showcase_components", props, Symbol[]; kwargs...)

dial(; kwargs...) = component("Dial", "dial", [:id, :value, :min, :max, :step, :label]; kwargs...)

# Call this from your module's __init__.
register_components() = DashBase.register_package(DashBase.ResourcePkg(
    "showcase_components", COMPONENT_DIR,
    [DashBase.Resource(relative_package_path = "showcase_components.js")];
    version = "0.1.0",
))
# [/dial-jl]

field_canvas(; kwargs...) = component("FieldCanvas", "field_canvas",
    [:id, :frame, :cols, :rows, :label, :strokes, :ready, :awake, :run]; kwargs...)
