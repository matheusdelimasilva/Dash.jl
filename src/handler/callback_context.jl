using .Contexts
const TriggeredParam = NamedTuple{(:prop_id, :value)}

function _trigger_id(prop_id)
    id = String(first(rsplit(prop_id, '.'; limit = 2)))
    startswith(id, "{") && endswith(id, "}") || return id
    return (; pairs(JSON3.read(id))...)
end

mutable struct CallbackContext
    response::HTTP.Response
    inputs::Dict{String, Any}
    states::Dict{String, Any}
    outputs_list::Vector{Any}
    inputs_list::Vector{Any}
    states_list::Vector{Any}
    triggered::Vector{TriggeredParam}
    triggered_id::Union{Nothing, String, NamedTuple}
    triggered_prop_ids::Dict{String, IdTypes}
    updated_props::Dict{String, Dict{String, Any}}
    headers::Dict{String, String}
    cookies::Dict{String, String}
    path::String
    args::Dict{String, String}
    remote::Union{Nothing, String}
    origin::String
    args_grouping::Any
    outputs_grouping::Any
    using_args_grouping::Bool
    using_outputs_grouping::Bool
    props_lock::ReentrantLock
    function CallbackContext(response, outputs_list, inputs_list, states_list, changed_props;
                             request = HTTP.Request("POST", "/"))
        input_values = inputs_list_to_dict(inputs_list)
        state_values = inputs_list_to_dict(states_list)
        triggered = TriggeredParam[(prop_id = id, value = get(input_values, id, nothing)) for id in changed_props]
        ids = Dict{String, IdTypes}(id => _trigger_id(id) for id in changed_props)
        first_id = isempty(triggered) ? nothing : ids[first(triggered).prop_id]
        headers = Dict{String, String}(request.headers)
        cookies = Dict{String, String}(c.name => c.value for c in HTTP.Cookies.cookies(request))
        return new(response, input_values, state_values, outputs_list, inputs_list, states_list,
                   triggered, first_id, ids, Dict{String, Dict{String, Any}}(), headers, cookies,
                   request.target, HTTP.URIs.queryparams(HTTP.URI(request.target)),
                   get(request.context, :dash_remote, nothing), HTTP.header(request, "Origin", ""),
                   vcat(inputs_list, states_list), outputs_list, false, false, ReentrantLock())
    end
end

const _callback_context_storage = TaskContextStorage()

function with_callback_context(f, context::CallbackContext)
    return with_context(f, _callback_context_storage, context)
end

"""
    callback_context()::CallbackContext

Get the current callback's inputs, outputs, response and request details.
`triggered_id` is the first changed component's string ID or pattern NamedTuple,
or `nothing` on initial load. `triggered_prop_ids` includes all changes.
`headers`, `cookies`, `path` (including query), `args`, `origin` and `remote` describe
the callback request. `remote` is the socket peer with `run_server` and can be
`nothing` for an embedded handler. Only available during callback execution, including in
tasks the callback starts with `Threads.@spawn` or `@async`.
"""
function callback_context()
    !has_context(_callback_context_storage) && error("callback_context() is only available from a callback processing function")
    return get_context(_callback_context_storage)
end

"""
    set_props(id, props)

Update component properties alongside a callback's declared outputs. Repeated
calls merge properties, with the last value for each property taking precedence.
For example, `set_props("status", (children = "Saved", hidden = false))`.

Tasks started by the callback (`Threads.@spawn`, `@async`) can call it too. Wait for them
before returning: the response carries the updates recorded so far, and later ones are lost.
"""
function set_props(id::Union{AbstractString, NamedTuple, AbstractDict}, props::Union{NamedTuple, AbstractDict})
    converted = Pair{String, Any}[]
    for (name, value) in pairs(props)
        value isa NoUpdate && continue
        prop = String(name)
        dash_value = DashBase.to_dash(value)
        push!(converted, prop => (prop == "figure" ? modernize_figure(dash_value) : dash_value))
    end
    isempty(converted) && return nothing
    ctx = callback_context()
    # A background job, or a task spawned by the callback, can call this while another
    # thread drains the same context, so writes and drains share a lock.
    lock(ctx.props_lock) do
        target = get!(Dict{String, Any}, ctx.updated_props, dep_id_string(id))
        for (prop, value) in converted
            target[prop] = value
        end
    end
    return nothing
end

"""
    take_updated_props!(ctx::CallbackContext)

Atomically remove and return the properties recorded with `set_props` so far.
"""
function take_updated_props!(ctx::CallbackContext)
    return lock(ctx.props_lock) do
        taken = ctx.updated_props
        ctx.updated_props = Dict{String, Dict{String, Any}}()
        taken
    end
end

function inputs_list_to_dict(list::AbstractVector)
    result = Dict{String, Any}()
    _item_to_dict!.(Ref(result), list)
    return result
end

dep_id_string(id::NamedTuple) = sorted_json(id)
dep_id_string(id::AbstractDict) = sorted_json((; (Symbol(k) => v for (k,v) in id)...))
dep_id_string(id::AbstractString) = String(id)
function _item_to_dict!(target::Dict{String, Any}, item)
    target["$(dep_id_string(item.id)).$(item.property)"] = get(item, :value, nothing)
end

_item_to_dict!(target::Dict{String, Any}, item::AbstractVector) =  _item_to_dict!.(Ref(target), item)
