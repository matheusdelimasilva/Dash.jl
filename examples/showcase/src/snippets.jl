# The "How to build this" sections show this app's own source, so the instructions cannot drift
# from the code that is running. Code between `# [name]` and `# [/name]` (or `// [name]` in
# JavaScript) can be shown with `snippet("name")`.

const SNIPPETS = Dict{String, String}()

function load_snippets!(file)
    name, lines = nothing, String[]
    for line in eachline(file)
        mark = match(r"^\s*(?:#|//) \[(/?)([\w-]+)\]\s*$", line)
        if isnothing(mark)
            isnothing(name) || push!(lines, line)
        elseif isempty(mark[1])
            isnothing(name) || error("$file: [$(mark[2])] starts inside [$name]")
            name = String(mark[2])
        else
            name == mark[2] || error("$file: [/$(mark[2])] closes [$name]")
            haskey(SNIPPETS, name) && error("$file: snippet [$name] exists twice")
            SNIPPETS[name] = dedent(lines)
            name, lines = nothing, String[]
        end
    end
    isnothing(name) || error("$file: [$name] is never closed")
end

function dedent(lines)
    margin = minimum((length(l) - length(lstrip(l)) for l in lines if !isempty(strip(l))); init = 100)
    return strip(join((chop(l; head = min(margin, length(l)), tail = 0) for l in lines), "\n"), '\n')
end

snippet(name) = SNIPPETS[name]
