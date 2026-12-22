using UUIDs

function format_tag(name ::String, attributes::Dict{String, String}, inner::String = ""; opened = false, closed = false)
    attrs_string = join(
        ["$k=\"$v\"" for (k, v) in attributes],
        " "
    )
    tag = "<$name $attrs_string"
    if closed
        tag *= "/>"
    elseif opened
        tag *= ">"
    else
        tag *= ">$inner</$name>"
    end
end

function interpolate_string(s::String; kwargs...)
    result = s
    for (k, v) in kwargs
        result = replace(result, "{%$(k)%}" =>  v)
    end
    return result
end

function validate_index(name::AbstractString, index::AbstractString, checks::Vector)
    missings = filter(checks) do check
        !occursin(check[2], index)
    end
    if !isempty(missings)
        error(
            string(
                "Missing item", (length(missings)>1 ? "s" : ""), " ",
                join(getindex.(missings, 1), ", "),
                " in ", name
            )
        )
    end
end

macro var_str(s)
    return Symbol(s)
end

function parse_props(s)
    function make_prop(part)
        m = match(r"^(?<id>[A-Za-z]+[\w\-\:\.]*)\.(?<prop>[A-Za-z]+[\w\-\:\.]*)$", strip(part))
        if isnothing(m)
            error("expected <id>.<property>[,<id>.<property>...] in $(part)")
        end

        return (Symbol(m[:id]), Symbol(m[:prop]))
    end

    props_parts = split(s, ",", keepempty = false)

    return map(props_parts) do part
        return make_prop(part)
    end
end

function generate_hash()
    return strip(string(UUIDs.uuid4()), '-')
end

sort_by_keys(data) =  (;sort!(collect(pairs(data)), by = (x)->x[1])...,)

sorted_json(data) = JSON3.write(sort_by_keys(data))

"""
    dash_json(value) -> String

JSON for values that come from user code. `NaN`, `Inf` and `-Inf` have no JSON form and become
`null`, as in Python Dash, so a figure with gaps in its data still renders.
"""
function dash_json(value)::String
    json = JSON3.write(value; allow_inf = true)
    return occursin("NaN", json) || occursin("Inf", json) ? _nonfinite_to_null(json) : json
end

# Replace the bare NaN / Infinity / -Infinity tokens `allow_inf` writes. Outside a string, valid
# JSON has no upper-case N or I and no minus sign without a digit, so those identify the tokens.
function _nonfinite_to_null(json::String)::String
    bytes = codeunits(json)
    n = length(bytes)
    out = IOBuffer(sizehint = n)
    in_string = false
    i = 1
    while i <= n
        b = bytes[i]
        if in_string
            write(out, b)
            if b == UInt8('\\') && i < n
                i += 1
                write(out, bytes[i])
            elseif b == UInt8('"')
                in_string = false
            end
            i += 1
        elseif b == UInt8('N') || b == UInt8('I') || (b == UInt8('-') && i < n && bytes[i + 1] == UInt8('I'))
            write(out, "null")
            i += 1
            while i <= n && isletter(Char(bytes[i]))
                i += 1
            end
        else
            b == UInt8('"') && (in_string = true)
            write(out, b)
            i += 1
        end
    end
    return String(take!(out))
end
