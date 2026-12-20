# Plotly.js 4 compatibility for figures produced by legacy (Plotly.js 2/3-era) code.
#
# `modernize_figure(fig)` takes the output of `DashBase.to_dash` (a Dict with String or Symbol
# keys, or a NamedTuple) and returns a copy where
#   * scattermapbox / densitymapbox / choroplethmapbox traces become scattermap / densitymap /
#     choroplethmap (and trace `subplot = "mapbox[N]"` becomes `"map[N]"`),
#   * `layout.mapbox[N]` becomes `layout.map[N]`,
#   * legacy `title = "text"`, `titlefont`, `titleside` on the layout, x/y axes, legend and
#     colorbars become `title.text`, `title.font`, `title.side`.
# Settings that are already modern win over legacy ones. The input is never mutated, containers
# are rebuilt copy-on-write (an unchanged figure is returned as-is), and only the figure's
# structure is visited, never the trace data arrays.

const _PC_TRACE_TYPES = Dict("scattermapbox" => "scattermap",
                             "densitymapbox" => "densitymap",
                             "choroplethmapbox" => "choroplethmap")

_pc_isc(x) = x isa AbstractDict || x isa NamedTuple
_pc_str(k) = String(k isa Symbol ? k : string(k))
_pc_like(k, s::AbstractString) = k isa Symbol ? Symbol(s) : String(s)
_pc_ents(x) = Pair{Any,Any}[k => v for (k, v) in pairs(x)]
_pc_find(e, name) = findfirst(p -> _pc_str(p.first) == name, e)
_pc_build(::NamedTuple, e) = (; (Symbol(_pc_str(k)) => v for (k, v) in e)...)
_pc_build(x::AbstractDict, e) = Dict{keytype(x),Any}(e)

# Apply `f` to the values whose key name satisfies `pred`; rebuild `c` only if some value changed.
function _pc_map(c, pred, f)
    _pc_isc(c) || return c
    e = nothing
    for (i, (k, v)) in enumerate(pairs(c))
        pred(_pc_str(k)) || continue
        nv = f(v)
        if nv !== v
            e === nothing && (e = _pc_ents(c))
            e[i] = k => nv
        end
    end
    return e === nothing ? c : _pc_build(c, e)
end

# Apply `f` to each element of a vector/tuple of containers (traces, frames).
function _pc_each(v, f)
    (v isa AbstractVector || v isa Tuple) || return v
    nv = [f(x) for x in v]
    return all(i -> nv[i] === v[i], eachindex(v)) ? v : (v isa Tuple ? Tuple(nv) : nv)
end

# title::String / titlefont / titleside  ->  title{text,font,side}
function _pc_title(c)
    _pc_isc(c) || return c
    e = _pc_ents(c)
    ti, tf, ts = _pc_find(e, "title"), _pc_find(e, "titlefont"), _pc_find(e, "titleside")
    t = ti === nothing ? nothing : e[ti].second
    legacy_text = t isa AbstractString
    (legacy_text || tf !== nothing || ts !== nothing) || return c
    k0 = e[something(ti, tf, ts)].first
    te = _pc_isc(t) ? _pc_ents(t) : Pair{Any,Any}[]
    legacy_text && push!(te, _pc_like(k0, "text") => t)
    for (idx, name) in ((tf, "font"), (ts, "side"))
        idx === nothing && continue
        _pc_find(te, name) === nothing && push!(te, _pc_like(k0, name) => e[idx].second)
    end
    nt = _pc_build(_pc_isc(t) ? t : c, te)
    ti === nothing ? push!(e, _pc_like(k0, "title") => nt) : (e[ti] = e[ti].first => nt)
    deleteat!(e, sort!(Int[i for i in (tf, ts) if i !== nothing]))
    return _pc_build(c, e)
end

_pc_isname(v) = v isa Union{AbstractString,Symbol}

function _pc_trace(t)
    _pc_isc(t) || return t
    t = _pc_map(t, ==("type"), v -> _pc_isname(v) && haskey(_PC_TRACE_TYPES, String(v)) ?
                                    _pc_like(v, _PC_TRACE_TYPES[String(v)]) : v)
    t = _pc_map(t, ==("subplot"), v -> _pc_isname(v) && occursin(r"^mapbox\d*$", String(v)) ?
                                       _pc_like(v, "map" * String(v)[7:end]) : v)
    t = _pc_map(t, ==("colorbar"), _pc_title)
    return _pc_map(t, ==("marker"), m -> _pc_map(m, ==("colorbar"), _pc_title))
end

function _pc_layout(l)
    _pc_isc(l) || return l
    l = _pc_title(l)
    l = _pc_map(l, n -> n == "legend" || occursin(r"^[xy]axis\d*$", n), _pc_title)
    l = _pc_map(l, n -> occursin(r"^coloraxis\d*$", n),
                ca -> _pc_map(ca, ==("colorbar"), _pc_title))
    e = _pc_ents(l)
    idx = findall(p -> occursin(r"^mapbox\d*$", _pc_str(p.first)), e)
    isempty(idx) && return l
    names = Set(_pc_str(p.first) for p in e)
    for i in idx
        new = "map" * _pc_str(e[i].first)[7:end]
        new in names ? (e[i] = nothing => nothing) : (e[i] = _pc_like(e[i].first, new) => e[i].second)
    end
    return _pc_build(l, filter(p -> p.first !== nothing, e))
end

_pc_frame(f) = _pc_map(_pc_map(f, ==("data"), v -> _pc_each(v, _pc_trace)), ==("layout"), _pc_layout)

"""
    modernize_figure(fig)

Return `fig` (a `DashBase.to_dash` result: `Dict` with `String`/`Symbol` keys, or `NamedTuple`)
converted for Plotly.js 4: `*mapbox` traces -> `*map`, `layout.mapbox` -> `layout.map`, legacy
`title`/`titlefont`/`titleside` -> nested `title`. Non-mutating; modern figures come back as-is.
"""
function modernize_figure(fig)
    _pc_isc(fig) || return fig
    fig = _pc_map(fig, ==("data"), v -> _pc_each(v, _pc_trace))
    fig = _pc_map(fig, ==("layout"), _pc_layout)
    return _pc_map(fig, ==("frames"), v -> _pc_each(v, _pc_frame))
end
