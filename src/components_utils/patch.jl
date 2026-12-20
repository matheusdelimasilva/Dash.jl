# Partial property updates ("Patch"), protocol of Dash >= 2.9 (`dash/_patch.py`,
# renderer `actions/patch.ts`). A callback returns a `Patch`; the renderer applies its
# operations to the current prop value instead of replacing it.

export Patch, remove!

const _PATCH_MARK = "__dash_patch_update"

struct _PatchNoop end  # returned by `p[..] += x` so the following `setindex!` is skipped

"""
    Patch()

Write-only proxy of the current value of an `Output` prop (a `Dict`/`Vector` on the
frontend). Indexing builds a path, mutations record operations; return the `Patch`
from a callback and only those changes are sent to the browser.

```julia
p = Patch()
p["layout"]["title"]["text"] = "Hello"      # Assign
push!(p["data"], Dict("y" => [1, 2]))        # Append  (also: pushfirst!, append!, insert!)
p["data"][1]["name"] = "first"               # integer index is 1-based
p["count"] += 1                              # Add (also -=, *=, /=)
merge!(p["style"], Dict("color" => "red"))   # Merge
delete!(p, "obsolete"); remove!(p["tags"], "old"); reverse!(p["rows"]); empty!(p["rows"])
```

Keys may be `String`/`Symbol` (dict keys) or `Integer` (list positions). Positive
integers are **1-based** and sent as `i - 1`. Negative integers are passed through to
the renderer unchanged (Python-style): `-1` is the last item, `-2` the one before.
`0` is rejected. For `insert!(p, i, x)` `i` is the 1-based position the new item gets
(`length + 1` appends); negative `i` is renderer-style (`-1` inserts before the last item).

Operations apply in order. Reading values or iterating a `Patch` is not possible.
`Patch` serializes through JSON3 and passes `DashBase.to_dash` unchanged; values may be
components, figures, etc. Arithmetic (`+ - * /` with a number) records `Add/Sub/Mul/Div`;
`p["n"] += 1` works because the recorded op returns a no-op marker that `setindex!` ignores.
"""
struct Patch
    location::Vector{Any}
    operations::Vector{Any}   # shared by every child Patch of the same root
end
Patch() = Patch(Any[], Any[])

_pkey(k::AbstractString) = String(k)
_pkey(k::Symbol) = String(k)
function _pkey(k::Integer)
    k == 0 && throw(ArgumentError("Patch indices are 1-based (use negative values to count from the end); got 0"))
    return k > 0 ? Int(k) - 1 : Int(k)
end
_pkey(k) = throw(ArgumentError("invalid Patch key $(repr(k)): use a String, Symbol or Integer"))

_ppos(i::Integer) = _pkey(i)  # list position, same conversion

function _record!(p::Patch, name::String, location, params = (;))
    push!(p.operations, (operation = name, location = collect(Any, location), params = params))
    return nothing
end
_val(v) = (value = DashBase.to_dash(v),)

Base.getindex(p::Patch, k) = Patch(Any[p.location..., _pkey(k)], p.operations)
Base.getindex(p::Patch, k, ks...) = foldl(getindex, ks; init = p[k])
Base.setindex!(p::Patch, ::_PatchNoop, k) = p
Base.setindex!(p::Patch, v, k) = (_record!(p, "Assign", (p.location..., _pkey(k)), _val(v)); p)
Base.setindex!(p::Patch, v, k, ks...) = setindex!(p[k], v, ks...)
Base.delete!(p::Patch, k) = (_record!(p, "Delete", (p.location..., _pkey(k))); p)

Base.push!(p::Patch, v) = (_record!(p, "Append", p.location, _val(v)); p)
Base.push!(p::Patch, v, vs...) = push!(push!(p, v), vs...)
Base.pushfirst!(p::Patch, v) = (_record!(p, "Prepend", p.location, _val(v)); p)
function Base.append!(p::Patch, vs)
    vs isa Union{AbstractVector, Tuple} || throw(ArgumentError("append! expects a vector or tuple, got $(typeof(vs))"))
    _record!(p, "Extend", p.location, (value = DashBase.to_dash(collect(Any, vs)),))
    return p
end
Base.insert!(p::Patch, i::Integer, v) = (_record!(p, "Insert", p.location, (index = _ppos(i), value = DashBase.to_dash(v))); p)
Base.empty!(p::Patch) = (_record!(p, "Clear", p.location); p)
Base.reverse!(p::Patch) = (_record!(p, "Reverse", p.location); p)

"""
    remove!(p::Patch, value)

Record a `Remove` operation: the renderer filters every item equal to `value` out of the list at `p`.
"""
remove!(p::Patch, v) = (_record!(p, "Remove", p.location, _val(v)); p)

"""
    merge!(p::Patch, dict)
    merge!(p::Patch; kwargs...)

Record a `Merge`: the keys of `dict` are shallow-merged into the dictionary at `p`.
"""
Base.merge!(p::Patch, d::Union{AbstractDict, NamedTuple}) = (_record!(p, "Merge", p.location, _val(d)); p)
Base.merge!(p::Patch; kw...) = merge!(p, (; kw...))

for (op, name) in ((:+, "Add"), (:-, "Sub"), (:*, "Mul"), (:/, "Div"))
    @eval function Base.$op(p::Patch, x::Number)
        _record!(p, $name, p.location, (value = x,))
        return isempty(p.location) ? p : _PatchNoop()   # root: `p += 1` keeps `p` bound
    end
end

Base.iterate(::Patch) = throw(ArgumentError("Patch objects are write-only, you cannot iterate them."))
Base.show(io::IO, p::Patch) = print(io, "Patch(location=", p.location, ", operations=", length(p.operations), ")")

JSON3.StructTypes.StructType(::Type{Patch}) = JSON3.StructTypes.DictType()
JSON3.StructTypes.keyvaluepairs(p::Patch) = (Symbol(_PATCH_MARK) => _PATCH_MARK, :operations => p.operations)
