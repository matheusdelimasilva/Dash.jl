module Contexts

using ScopedValues: ScopedValue, with

export TaskContextStorage, with_context, has_context, get_context

"""
    TaskContextStorage()

Holds a value for the duration of a `with_context` call. Tasks started inside that
call (`Threads.@spawn`, `@async`, `Threads.@threads`) inherit the value and keep it even if they
outlive the call. Unrelated tasks never see it.
"""
struct TaskContextStorage
    scoped::ScopedValue{Union{Nothing, Some{Any}}}
    TaskContextStorage() = new(ScopedValue{Union{Nothing, Some{Any}}}(nothing))
end

@static if VERSION >= v"1.11"
    with_context(f, context::TaskContextStorage, value) = with(f, context.scoped => Some{Any}(value))

    current_item(context::TaskContextStorage) = context.scoped[]
else
    # Before Julia 1.11, ScopedValues.jl keeps the scope in the task's logger, so a plain
    # `with_logger` in user code hides it. The task-local copy keeps the context visible there.
    function with_context(f, context::TaskContextStorage, value)
        item = Some{Any}(value)
        return task_local_storage(context, item) do
            with(f, context.scoped => item)
        end
    end

    current_item(context::TaskContextStorage) =
        get(() -> context.scoped[], task_local_storage(), context)
end

has_context(context::TaskContextStorage) = !isnothing(current_item(context))

function get_context(context::TaskContextStorage)
    item = current_item(context)
    isnothing(item) && throw(ArgumentError("context is not set"))
    return something(item)
end

end
