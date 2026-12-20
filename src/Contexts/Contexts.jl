module Contexts

using DataStructures: Stack

export TaskContextStorage, with_context, has_context, get_context

mutable struct ContextItem{T}
    value::T
    ContextItem(value::T) where {T} = new{T}(value)
end

struct TaskContextStorage
    storage::Dict{UInt64, Stack{ContextItem}}
    guard::ReentrantLock
    TaskContextStorage() = new(Dict{UInt64, Stack{ContextItem}}(), ReentrantLock())
end

#threads are runing as tasks too, so this id also unique for different threads
curr_task_id() = objectid(current_task())

# Not thread safe: callers must hold `context.guard`. Allocates an entry for the task.
get_curr_stack!(context::TaskContextStorage) = get!(Stack{ContextItem}, context.storage, curr_task_id())

# Not thread safe: callers must hold `context.guard`. Never allocates an entry.
get_curr_stack(context::TaskContextStorage) = get(context.storage, curr_task_id(), nothing)

function Base.push!(context::TaskContextStorage, item::ContextItem)
    lock(context.guard) do
        push!(get_curr_stack!(context), item)
    end
end

function Base.pop!(context::TaskContextStorage)
    return lock(context.guard) do
        stack = get_curr_stack(context)
        (stack === nothing || isempty(stack)) && throw(ArgumentError("context is not set"))
        item = pop!(stack)
        # release the entry of this task once its stack is empty
        isempty(stack) && delete!(context.storage, curr_task_id())
        return item
    end
end

function Base.isempty(context::TaskContextStorage)
    return lock(context.guard) do
        stack = get_curr_stack(context)
        return stack === nothing || isempty(stack)
    end
end

function with_context(f, context::TaskContextStorage, item::ContextItem)
    push!(context, item)
    try
        return f()
    finally
        pop!(context)
    end
end

with_context(f, context::TaskContextStorage, item) = with_context(f, context, ContextItem(item))

has_context(context::TaskContextStorage) = !isempty(context)

function get_context(context::TaskContextStorage)
    return lock(context.guard) do
        stack = get_curr_stack(context)
        (stack === nothing || isempty(stack)) && throw(ArgumentError("context is not set"))
        return first(stack).value
    end
end

end
