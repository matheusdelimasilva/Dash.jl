struct _LeafSlot
    kind::Symbol
    index::Int
end

struct _NamedTupleGroup{K}
    items::Vector{Any}
end

struct _DictGroup
    keys::Vector{Any}
    items::Vector{Any}
end

struct _TupleGroup
    items::Vector{Any}
end

struct _VectorGroup
    items::Vector{Any}
end

const _CompositeGroup = Union{_NamedTupleGroup, _DictGroup, _TupleGroup, _VectorGroup}

function _compile_output_schema(spec::Output, flat_outputs::Vector{Output})
    push!(flat_outputs, spec)
    return _LeafSlot(:output, length(flat_outputs))
end

function _compile_output_schema(spec::NamedTuple, flat_outputs::Vector{Output})
    ks = keys(spec)
    items = Any[_compile_output_schema(spec[k], flat_outputs) for k in ks]
    return _NamedTupleGroup{ks}(items)
end

function _ordered_dict_keys(spec::AbstractDict)
    ks = collect(Any, keys(spec))
    if spec isa Dict && length(ks) > 1
        try
            sort!(ks)
        catch
            sort!(ks; by = repr)
        end
    end
    return ks
end

function _compile_output_schema(spec::AbstractDict, flat_outputs::Vector{Output})
    ks = _ordered_dict_keys(spec)
    items = Any[_compile_output_schema(spec[k], flat_outputs) for k in ks]
    return _DictGroup(ks, items)
end

function _compile_output_schema(spec::Tuple, flat_outputs::Vector{Output})
    items = Any[_compile_output_schema(el, flat_outputs) for el in spec]
    return _TupleGroup(items)
end

function _compile_output_schema(spec::AbstractVector, flat_outputs::Vector{Output})
    items = Any[_compile_output_schema(el, flat_outputs) for el in spec]
    return _VectorGroup(items)
end

function _compile_output_schema(spec, ::Vector{Output})
    error(
        "Grouped callback `outputs` leaves must be `Output` dependencies " *
        "(optionally nested in `NamedTuple`, `Dict`, `Tuple`, or `Vector`). Got $(typeof(spec)): $(repr(spec))"
    )
end

function _compile_arg_schema(
    spec::Input,
    flat_inputs::Vector{Input},
    ::Vector{State};
    allow_input::Bool = true,
)
    !allow_input && error("Grouped callback `state` cannot contain `Input` dependencies. Got: $(repr(spec))")
    push!(flat_inputs, spec)
    return _LeafSlot(:input, length(flat_inputs))
end

function _compile_arg_schema(
    spec::State,
    ::Vector{Input},
    flat_states::Vector{State};
    allow_input::Bool = true,
)
    push!(flat_states, spec)
    return _LeafSlot(:state, length(flat_states))
end

function _compile_arg_schema(
    spec::NamedTuple,
    flat_inputs::Vector{Input},
    flat_states::Vector{State};
    allow_input::Bool = true,
)
    ks = keys(spec)
    items = Any[_compile_arg_schema(spec[k], flat_inputs, flat_states; allow_input = allow_input) for k in ks]
    return _NamedTupleGroup{ks}(items)
end

function _compile_arg_schema(
    spec::AbstractDict,
    flat_inputs::Vector{Input},
    flat_states::Vector{State};
    allow_input::Bool = true,
)
    ks = _ordered_dict_keys(spec)
    items = Any[_compile_arg_schema(spec[k], flat_inputs, flat_states; allow_input = allow_input) for k in ks]
    return _DictGroup(ks, items)
end

function _compile_arg_schema(
    spec::Tuple,
    flat_inputs::Vector{Input},
    flat_states::Vector{State};
    allow_input::Bool = true,
)
    items = Any[_compile_arg_schema(el, flat_inputs, flat_states; allow_input = allow_input) for el in spec]
    return _TupleGroup(items)
end

function _compile_arg_schema(
    spec::AbstractVector,
    flat_inputs::Vector{Input},
    flat_states::Vector{State};
    allow_input::Bool = true,
)
    items = Any[_compile_arg_schema(el, flat_inputs, flat_states; allow_input = allow_input) for el in spec]
    return _VectorGroup(items)
end

function _compile_arg_schema(spec, ::Vector{Input}, ::Vector{State}; allow_input::Bool = true)
    expected = allow_input ? "`Input` or `State`" : "`State`"
    error(
        "Grouped callback dependency leaves must be $(expected) " *
        "(optionally nested in `NamedTuple`, `Dict`, `Tuple`, or `Vector`). Got $(typeof(spec)): $(repr(spec))"
    )
end

_dict_key_type(ks::Vector{Any}) = isempty(ks) ? Any : mapreduce(typeof, promote_type, ks)

_schema_arg_type(::_LeafSlot) = Any
_schema_arg_type(::_NamedTupleGroup{K}) where {K} = NamedTuple{K}
_schema_arg_type(g::_DictGroup) = Dict{_dict_key_type(g.keys), Any}
_schema_arg_type(g::_TupleGroup) = Tuple{(_schema_arg_type(item) for item in g.items)...}
_schema_arg_type(::_VectorGroup) = Vector{Any}

_materialize_group(slot::_LeafSlot, leaf_fn) = leaf_fn(slot)
function _materialize_group(g::_NamedTupleGroup{K}, leaf_fn) where {K}
    return NamedTuple{K}(Tuple(_materialize_group(item, leaf_fn) for item in g.items))
end
function _materialize_group(g::_DictGroup, leaf_fn)
    K = _dict_key_type(g.keys)
    result = Dict{K, Any}()
    sizehint!(result, length(g.keys))
    for (k, item) in zip(g.keys, g.items)
        result[k] = _materialize_group(item, leaf_fn)
    end
    return result
end
_materialize_group(g::_TupleGroup, leaf_fn) = Tuple(_materialize_group(item, leaf_fn) for item in g.items)
_materialize_group(g::_VectorGroup, leaf_fn) = Any[_materialize_group(item, leaf_fn) for item in g.items]

function _normalize_grouping_id(id::AbstractString)
    s = String(id)
    if startswith(s, "{") && endswith(s, "}")
        parsed = JSON3.read(s)
        parsed isa AbstractDict && return _normalize_grouping_id(parsed)
    end
    return s
end
_normalize_grouping_id(id::NamedTuple) = id
function _normalize_grouping_id(id::AbstractDict)
    sorted_pairs = sort!(Pair{Symbol, Any}[Symbol(k) => v for (k, v) in id]; by = first)
    return (; sorted_pairs...)
end

_input_grouping_leaf(items::AbstractVector, triggered_ids) =
    [_input_grouping_leaf(item, triggered_ids) for item in items]

function _input_grouping_leaf(item, triggered_ids)
    raw_id = item.id
    str_id = dep_id_string(raw_id)
    prop = String(item.property)
    return (
        id = _normalize_grouping_id(raw_id),
        property = prop,
        value = get(item, :value, nothing),
        str_id = str_id,
        triggered = haskey(triggered_ids, "$(str_id).$(prop)"),
    )
end

_output_grouping_leaf(items::AbstractVector) = [_output_grouping_leaf(item) for item in items]

function _output_grouping_leaf(item)
    raw_id = item.id
    prop = String(first(split(String(item.property), '@'; limit = 2)))
    return (
        id = _normalize_grouping_id(raw_id),
        property = prop,
    )
end

function _build_args_grouping(ctx, input_schema, state_schema)
    triggered_ids = ctx.triggered_prop_ids
    leaf_fn = slot -> begin
        raw = slot.kind === :input ? ctx.inputs_list[slot.index] : ctx.states_list[slot.index]
        _input_grouping_leaf(raw, triggered_ids)
    end
    inputs_group = _materialize_group(input_schema, leaf_fn)
    isnothing(state_schema) && return inputs_group
    return (inputs = inputs_group, state = _materialize_group(state_schema, leaf_fn))
end

function _build_outputs_grouping(ctx, output_schema)
    isnothing(output_schema) && return Any[]
    return _materialize_group(output_schema, slot -> _output_grouping_leaf(ctx.outputs_list[slot.index]))
end

function _populate_grouped_context!(
    ctx,
    input_schema,
    state_schema,
    output_schema,
    using_args::Bool,
    using_outputs::Bool,
)
    args_grouping = _build_args_grouping(ctx, input_schema, state_schema)
    outputs_grouping = _build_outputs_grouping(ctx, output_schema)
    if hasproperty(ctx, :args_grouping)
        ctx.args_grouping = args_grouping
        ctx.outputs_grouping = outputs_grouping
        ctx.using_args_grouping = using_args
        ctx.using_outputs_grouping = using_outputs
    end
    return nothing
end

function _format_grouping_path(path::Tuple)
    isempty(path) && return "root"
    parts = String["root"]
    for seg in path
        if seg isa Integer
            push!(parts, "[$(seg)]")
        elseif seg isa Symbol
            push!(parts, ".$(seg)")
        else
            push!(parts, "[$(repr(seg))]")
        end
    end
    return join(parts)
end

function _grouping_key_error(path::Tuple, expected, actual, value)
    return "Invalid keys at $(_format_grouping_path(path)): expected $(expected), got $(actual) in $(repr(value))"
end

function _fill_no_update!(dest::Vector{Any}, slot::_LeafSlot)
    dest[slot.index] = NoUpdate()
    return nothing
end

function _fill_no_update!(dest::Vector{Any}, group::_CompositeGroup)
    for item in group.items
        _fill_no_update!(dest, item)
    end
    return nothing
end

function _flatten_grouped_result!(dest::Vector{Any}, schema, value, path::Tuple)
    value isa NoUpdate && return _fill_no_update!(dest, schema)
    return _flatten_grouped_value!(dest, schema, value, path)
end

function _flatten_grouped_value!(dest::Vector{Any}, slot::_LeafSlot, value, ::Tuple)
    dest[slot.index] = value
    return nothing
end

function _flatten_grouped_value!(dest::Vector{Any}, schema::_NamedTupleGroup{K}, value, path::Tuple) where {K}
    if value isa NamedTuple
        actual = keys(value)
        if length(actual) != length(K) || !all(k -> k in actual, K)
            throw(InvalidCallbackReturnValue(_grouping_key_error(path, K, actual, value)))
        end
        for (k, subschema) in zip(K, schema.items)
            _flatten_grouped_result!(dest, subschema, value[k], (path..., k))
        end
        return nothing
    elseif value isa AbstractDict
        if length(value) != length(K)
            throw(InvalidCallbackReturnValue(_grouping_key_error(path, K, collect(keys(value)), value)))
        end
        for (k, subschema) in zip(K, schema.items)
            subval = if haskey(value, k)
                value[k]
            elseif haskey(value, String(k))
                value[String(k)]
            else
                throw(InvalidCallbackReturnValue(_grouping_key_error(path, K, collect(keys(value)), value)))
            end
            _flatten_grouped_result!(dest, subschema, subval, (path..., k))
        end
        return nothing
    end
    throw(InvalidCallbackReturnValue(
        "Expected NamedTuple or Dict at $(_format_grouping_path(path)) with keys $(K), got $(typeof(value)): $(repr(value))"
    ))
end

function _flatten_grouped_value!(dest::Vector{Any}, schema::_DictGroup, value, path::Tuple)
    if value isa AbstractDict
        if length(value) != length(schema.keys) || !all(k -> haskey(value, k), schema.keys)
            throw(InvalidCallbackReturnValue(_grouping_key_error(path, schema.keys, collect(keys(value)), value)))
        end
        for (k, subschema) in zip(schema.keys, schema.items)
            _flatten_grouped_result!(dest, subschema, value[k], (path..., k))
        end
        return nothing
    elseif value isa NamedTuple
        if length(value) != length(schema.keys)
            throw(InvalidCallbackReturnValue(_grouping_key_error(path, schema.keys, keys(value), value)))
        end
        seen = Set{Symbol}()
        for (k, subschema) in zip(schema.keys, schema.items)
            if !(k isa Union{Symbol, AbstractString})
                throw(InvalidCallbackReturnValue(
                    "Expected Dict at $(_format_grouping_path(path)) with keys $(schema.keys), got NamedTuple."
                ))
            end
            sk = Symbol(k)
            if sk in seen || !haskey(value, sk)
                throw(InvalidCallbackReturnValue(_grouping_key_error(path, schema.keys, keys(value), value)))
            end
            push!(seen, sk)
            _flatten_grouped_result!(dest, subschema, value[sk], (path..., k))
        end
        return nothing
    end
    throw(InvalidCallbackReturnValue(
        "Expected Dict or NamedTuple at $(_format_grouping_path(path)) with keys $(schema.keys), got $(typeof(value)): $(repr(value))"
    ))
end

function _flatten_grouped_value!(dest::Vector{Any}, schema::Union{_TupleGroup, _VectorGroup}, value, path::Tuple)
    if !(value isa Tuple || value isa AbstractVector)
        throw(InvalidCallbackReturnValue(
            "Expected Tuple or Vector at $(_format_grouping_path(path)) of length $(length(schema.items)), got $(typeof(value)): $(repr(value))"
        ))
    end
    if length(value) != length(schema.items)
        throw(InvalidCallbackReturnValue(
            "Invalid length at $(_format_grouping_path(path)): expected $(length(schema.items)), got $(length(value))"
        ))
    end
    for (i, (subschema, subval)) in enumerate(zip(schema.items, value))
        _flatten_grouped_result!(dest, subschema, subval, (path..., i))
    end
    return nothing
end

"""
    callback!(func::Function, app::DashApp; outputs = nothing, inputs = nothing, state = nothing, kwargs...)

Register a callback with named or nested dependency groupings using `NamedTuple`, `Dict`, `Tuple`,
`Vector`, or single `Output`/`Input`/`State` leaves.

`inputs` is passed to `func` as a single structured Julia argument preserving names, nesting, and
declaration order (including mixed `State` leaves). If `state` is also provided separately, `func`
receives `(grouped_inputs, grouped_state)`.

Return values are validated against the `outputs` shape and flattened by declared names; `no_update()`
is accepted for the entire callback, any nested output group, or individual leaves. During execution,
`callback_context().args_grouping` and `callback_context().outputs_grouping` mirror the declared
structure, with `(id, property, value, str_id, triggered)` descriptors for input and state leaves.
Extra keyword arguments (such as `prevent_initial_call`, `running`, or `on_error`) are forwarded to
the positional `callback!` registration.

# Examples
```julia
callback!(
    app;
    outputs = (summary = Output("summary", "children"), detail = Output("detail", "children")),
    inputs = (book = Input("book", "value"), count = Input("count", "value"), note = State("note", "value")),
) do args
    (summary = args.book, detail = "\$(args.count) (\$(args.note))")
end
```
"""
function callback!(
    func::Function,
    app::DashApp;
    outputs = nothing,
    inputs = nothing,
    state = nothing,
    kwargs...,
)
    isnothing(inputs) && error("The callback method requires that one or more properly formatted inputs are passed.")

    flat_outputs = Output[]
    raw_output_schema = isnothing(outputs) ? nothing : _compile_output_schema(outputs, flat_outputs)
    output_schema = isempty(flat_outputs) ? nothing : raw_output_schema

    flat_inputs = Input[]
    flat_states = State[]
    input_schema = _compile_arg_schema(inputs, flat_inputs, flat_states; allow_input = true)
    state_schema = isnothing(state) ? nothing : _compile_arg_schema(state, flat_inputs, flat_states; allow_input = false)

    # Background callbacks with `progress` receive `set_progress` first, as in the positional form.
    # Streaming callbacks likewise receive their `emit` function first.
    has_progress = !isnothing(get(kwargs, :progress, nothing)) || get(kwargs, :stream, false) === true
    expected_sig = isnothing(state_schema) ?
        Tuple{_schema_arg_type(input_schema)} :
        Tuple{_schema_arg_type(input_schema), _schema_arg_type(state_schema)}
    has_progress && (expected_sig = Tuple{Any, expected_sig.parameters...})
    if !hasmethod(func, expected_sig)
        error(
            "The arguments of the specified callback function do not align with the grouped callback; " *
            (has_progress ? "expected `set_progress` followed by " : "expected ") *
            (isnothing(state_schema) ? "1 structured argument." : "2 arguments `(inputs, state)`.")
        )
    end

    n_inputs = length(flat_inputs)
    n_outputs = length(flat_outputs)
    using_args = !(input_schema isa _LeafSlot && isnothing(state_schema))
    using_outputs = !isnothing(output_schema) && !(output_schema isa _LeafSlot)

    wrapped = function (all_args...)
        progress_arg = has_progress ? (first(all_args),) : ()
        flat_args = has_progress ? Base.tail(all_args) : all_args
        if has_context(_callback_context_storage)
            _populate_grouped_context!(
                callback_context(),
                input_schema,
                state_schema,
                output_schema,
                using_args,
                using_outputs,
            )
        end

        arg_resolver = slot -> slot.kind === :input ? flat_args[slot.index] : flat_args[n_inputs + slot.index]
        grouped_inputs = _materialize_group(input_schema, arg_resolver)
        res = if isnothing(state_schema)
            func(progress_arg..., grouped_inputs)
        else
            func(progress_arg..., grouped_inputs, _materialize_group(state_schema, arg_resolver))
        end

        (isnothing(output_schema) || res isa NoUpdate) && return res
        output_schema isa _LeafSlot && return res

        flat_res = Vector{Any}(undef, n_outputs)
        _flatten_grouped_result!(flat_res, output_schema, res, ())
        return flat_res
    end

    if isnothing(output_schema)
        return callback!(wrapped, app, flat_inputs, flat_states; kwargs...)
    elseif output_schema isa _LeafSlot
        return callback!(wrapped, app, flat_outputs[1], flat_inputs, flat_states; kwargs...)
    else
        return callback!(wrapped, app, flat_outputs, flat_inputs, flat_states; kwargs...)
    end
end
