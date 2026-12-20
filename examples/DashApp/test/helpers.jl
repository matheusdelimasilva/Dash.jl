# Test helpers: start the app on a local port and speak the dash-renderer protocol.

const PORT = parse(Int, get(ENV, "DASHAPP_TEST_PORT", "8765"))
const BASE = "http://127.0.0.1:$PORT"

"Start `app` in a background task and wait until it answers."
function start_server(app; port = PORT)
    base = "http://127.0.0.1:$port"
    task = @async run_server(app, "127.0.0.1", port; debug = false)
    for _ in 1:150
        istaskfailed(task) && fetch(task)
        try
            r = HTTP.get(base * "/_dash-layout"; status_exception = false, readtimeout = 5, retry = false)
            r.status == 200 && return task
        catch
        end
        sleep(0.2)
    end
    error("Dash server did not start on port $port")
end

http_get(path; headers = [], base = BASE) = HTTP.get(base * path, headers; status_exception = false, retry = false)
json_get(path; base = BASE) = JSON3.read(String(http_get(path; base).body))

"The parsed `/_dash-dependencies` list."
dependencies(_; base = BASE) = json_get("/_dash-dependencies"; base)

"""
    AppTarget(name, base, deps, pages)

A running server the router tests can be pointed at: the manual router
(`pages = false`) or the Pages-mode app (`pages = true`).
"""
struct AppTarget
    name::String
    base::String
    deps::Any
    pages::Bool
end

"Find a callback by its output string, e.g. `\"page-content.children\"` or `\"..a.b...c.d..\"`."
function find_dep(output::AbstractString; deps = DEPS)
    idx = findfirst(d -> d[:output] == output, deps)
    isnothing(idx) && error("No callback with output $output. Known: $(join([d[:output] for d in deps], ", "))")
    return deps[idx]
end

"Find a callback whose output string contains `fragment`."
function find_dep_containing(fragment::AbstractString)
    matches = filter(d -> occursin(fragment, d[:output]), DEPS)
    length(matches) == 1 || error("Expected 1 callback containing $fragment, found $(length(matches))")
    return matches[1]
end

dep_key(d) = "$(d[:id]).$(d[:property])"

"""
    stringify_id(id)

The id string dash-renderer uses in `changedPropIds` and response keys:
plain ids as-is, dict ids as JSON with keys sorted.
"""
stringify_id(id::AbstractString) = String(id)
function stringify_id(id)
    pairs_ = sort([String(k) => v for (k, v) in pairs(id)]; by = first)
    return "{" * join(["$(JSON3.write(k)):$(JSON3.write(v))" for (k, v) in pairs_], ",") * "}"
end
prop_id(id, prop) = stringify_id(id) * "." * prop

"Split a dependency output string into its `(id, property)` parts."
function split_outputs(output::AbstractString)
    parts = startswith(output, "..") ? split(output[3:end-2], "...") : [output]
    return [begin
        id, prop = rsplit(p, "."; limit = 2)
        (id = startswith(id, "{") ? JSON3.read(replace(id, "\\." => ".")) : id, property = prop)
    end for p in parts]
end

"""
    callback(output; inputs, state, changed, outputs, raw)

POST to `/_dash-update-component` the way dash-renderer does.

- `inputs`, `state`: `Dict("id.prop" => value)` for plain dependencies.
  For wildcard (ALL/ALLSMALLER) dependencies pass the full list of
  `(id = Dict(...), property = ..., value = ...)` entries under the
  dependency's position: `Dict(2 => [...])`, via `wild_inputs` / `wild_state`.
- `changed`: prop ids that triggered the call (defaults to the first input).
- `outputs`: override the `outputs` field (needed for MATCH outputs).
- `base`, `deps`: server URL and its dependency list, for a second server
  (defaults to the main test app).

Returns `(status, response)` where `response` is the parsed `response` object
(or `nothing` for 204 / errors).
"""
function callback(output::AbstractString;
                  inputs = Dict{String,Any}(), state = Dict{String,Any}(),
                  wild_inputs = Dict{Int,Any}(), wild_state = Dict{Int,Any}(),
                  changed = nothing, outputs = nothing, base = BASE, deps = DEPS)
    dep = find_dep(output; deps)
    build(list, values, wild) = [haskey(wild, i) ? wild[i] :
                                 (id = d[:id], property = d[:property], value = get(values, dep_key(d), nothing))
                                 for (i, d) in enumerate(list)]
    in_list = build(dep[:inputs], inputs, wild_inputs)
    st_list = build(dep[:state], state, wild_state)
    outs = something(outputs, begin
        o = split_outputs(dep[:output])
        startswith(dep[:output], "..") ? o : o[1]
    end)
    if isnothing(changed)
        first_in = isempty(in_list) ? nothing : in_list[1]
        first_in isa AbstractVector && (first_in = isempty(first_in) ? nothing : first_in[1])
        changed = isnothing(first_in) ? String[] : [prop_id(first_in.id, first_in.property)]
    end
    body = JSON3.write((output = dep[:output], outputs = outs, inputs = in_list, state = st_list,
                        changedPropIds = changed))
    r = HTTP.post(base * "/_dash-update-component", ["Content-Type" => "application/json"], body;
                  status_exception = false, retry = false)
    r.status == 200 || return r.status, nothing
    return r.status, JSON3.read(String(r.body))[:response]
end

"Value of `id.prop` in a callback response."
resp(response, id, prop) = response[Symbol(id)][Symbol(prop)]

"Walk a serialized component tree (JSON) and collect every node."
function walk_nodes(node, acc = Any[])
    if node isa AbstractDict && haskey(node, :props) && haskey(node, :type)
        push!(acc, node)
        for v in values(node[:props])
            walk_nodes(v, acc)
        end
    elseif node isa AbstractVector
        foreach(n -> walk_nodes(n, acc), node)
    end
    return acc
end

"Serialize a component (or tree) to JSON and parse it back, as the browser sees it."
as_json(component) = JSON3.read(JSON3.write(component))

"All string ids in a JSON component tree."
string_ids(tree) = [String(n[:props][:id]) for n in walk_nodes(tree) if get(n[:props], :id, nothing) isa AbstractString]

"Text content of a JSON component tree, concatenated."
function tree_text(node)
    node isa AbstractString && return node
    node isa Number && return string(node)
    node isa AbstractVector && return join(tree_text.(node), " ")
    if node isa AbstractDict && haskey(node, :props)
        return tree_text(get(node[:props], :children, ""))
    end
    return ""
end

# --- known issues -------------------------------------------------------------

"Run known-issue checks as hard tests (for a replacement that should fix them)."
const STRICT = get(ENV, "DASHAPP_STRICT", "false") == "true"
const KNOWN_ISSUES = Pair{String,Bool}[]

"""
    known_issue(f, description)

Behaviour that is correct Dash semantics but broken in the baseline Dash.jl.
`f()` must return `true` when the behaviour is correct. By default the outcome
is recorded and reported at the end without failing the suite; with
`DASHAPP_STRICT=true` it becomes a normal `@test`.
"""
function known_issue(f, description)
    ok = try
        f() === true
    catch
        false
    end
    push!(KNOWN_ISSUES, description => ok)
    STRICT && @test ok
    return ok
end

function report_known_issues()
    isempty(KNOWN_ISSUES) && return
    println("\nKnown issues (", STRICT ? "strict" : "reported only", "):")
    for (desc, ok) in unique(KNOWN_ISSUES)
        println("  ", ok ? "[fixed]   " : "[present] ", desc)
    end
end
