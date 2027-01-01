# "No elementary antiderivative" as an answer (benches F and H). Some rows have integrands without an antiderivative in
# elementary functions (powers, roots, exponentials, logarithms, trigonometric functions, and their inverses). A system
# that says so has answered, if the statement is right.
#
# What counts as the statement: a result that the system itself documents as one, never an integral returned
# unevaluated as such. An adapter whose system has one defines
#
#   STATES_NONELEMENTARY(out, integrand) -> a text that says how, or nothing
#
# The rows are in <bench>/nonelementary.tsv: the row, the basis, and the reason. The basis is
#   proved   a written argument (docs/nonelementary.md)
#   FriCAS   FriCAS's own documented statement alone; no proof and no formula is known to us
#   open     nobody knows: neither a formula nor the statement counts
# A row that isn't in the file has a formula. A verified elementary formula, of whichever system, takes a row out.

const NONELEMENTARY_BASES = ("proved", "FriCAS", "open")

function read_nonelementary(path)
    rows = Dict{String,NamedTuple{(:basis, :reason),Tuple{String,String}}}()
    isfile(path) || return rows
    for line in eachline(path)
        (isempty(line) || startswith(line, "#") || startswith(line, "row\t")) && continue
        f = split(line, '\t')
        length(f) == 3 && f[2] in NONELEMENTARY_BASES || error("$path: $line")
        haskey(rows, f[1]) && error("$path: row $(f[1]) twice")
        rows[String(f[1])] = (basis = String(f[2]), reason = String(f[3]))
    end
    rows
end
nonelementary_rows(bench) = read_nonelementary(joinpath(@__DIR__, "..", bench, "nonelementary.tsv"))
# the row of a case: bench F starts a case's name with the row's number, bench H with the rule's name
nonelementary_row(case) = String(first(split(case, ' ')))

const ELEMENTARY = Set(Symbol.(["sqrt", "cbrt", "exp", "ln", "log", "abs", "sign",
    (p * f * h for f in ("sin", "cos", "tan", "cot", "sec", "csc") for p in ("", "arc", "a") for h in ("", "h"))...]))
# whether a text in the syntax of benches F and H has elementary functions alone; undefined functions are none
function elementary_text(s::AbstractString)
    ex = try Meta.parse(s) catch; return false end
    ok(e) = !(e isa Expr) || (e.head === :call ? (e.args[1] in (:+, :-, :*, :/, :^) || e.args[1] in ELEMENTARY) && all(ok, e.args[2:end]) : false)
    !(ex isa Expr && ex.head in (:error, :incomplete)) && ok(ex)
end

# whether an answer's text is one integral sign around everything, in the notation integral(f, x)
function whole_integral(s::AbstractString)
    s = strip(s)
    startswith(s, "integral(") && endswith(s, ")") || return false
    depth = 0
    for (i, c) in pairs(s)
        depth += (c == '(') - (c == ')')
        c == ')' && depth == 0 && return i == lastindex(s)
    end
    false
end
# FriCAS's user guide (ugProblemIntegration, https://fricas.github.io): "Given an elementary function to integrate,
# FriCAS returns a formal integral as above only when it can prove that the integral is not elementary and not when it
# cannot determine the integral"; https://wiki.fricas.org/RischImplementationStatus says the same, and that an
# unimplemented part of the algorithm is signalled by an error. So it is a statement for an integrand of elementary functions
# alone, and about the whole integrand. Its limits: docs/methodology.md.
fricas_statement(answer, integrand) =
    whole_integral(answer) && elementary_text(integrand) ? "FriCAS returned a formal integral of an elementary function" : nothing

# whether `F`, a function of the point, is an antiderivative of the integrand at four points at least, and at every one
# where the integrand is real
function is_antiderivative(F, f, params; h = 1e-5)
    n = 0
    for x0 in (FPOINTS..., 1.3, 1.7, 2.3, 3.1)
        at(g, x) = try ComplexF64(g(merge(Dict{Symbol,Any}(params), Dict(:x => x)))) catch; ComplexF64(NaN) end
        fx, d = at(f, x0), (at(F, x0 + h) - at(F, x0 - h)) / (2h)
        isfinite(abs(fx)) && isfinite(abs(d)) || continue
        if abs(d - fx) > 2e-4 * max(abs(fx), 1.0) + 1e-7
            abs(imag(fx)) <= 1e-9 * abs(fx) && return false
            continue                         # where the integrand isn't real, the formula may be on another branch
        end
        abs(d - fx) <= 1e-2 * abs(fx) && (n += 1)
    end
    n >= 4
end

"""
    statement_status(row, known, integrand, params, how; system)

Status and note for a system's statement `how` that the row's integrand has no elementary antiderivative. `row` is the
row's entry in nonelementary.tsv or nothing, and `known` the text of the antiderivative that the source gives: where
that is an elementary one, the statement is wrong.
"""
function statement_status(row, known, integrand, params, how; system = "")
    if row !== nothing && row.basis != "open"
        own = row.basis == "FriCAS" && occursin("FriCAS", system) ? ", this system's own word" : ""
        return (:verified_nonelementary, "no elementary antiderivative: $how; basis: $(row.basis)$own; $(row.reason)")
    end
    names = Symbol[:x; sort!(collect(keys(params)); by = string)]
    elementary_text(known) && is_antiderivative(make_evaluator(known, names), make_evaluator(String(integrand), names), params) &&
        return (:wrong, "states that there is no elementary antiderivative ($how), but there is one: the source's")
    row !== nothing && return (:unverified, "no elementary antiderivative: $how; open: $(row.reason)")
    (:unsolved, "no elementary antiderivative: $how; this row has a formula, which the statement isn't")
end

# the statement of an answer with its status, or nothing where the answer is none
function nonelementary_status(rows, prob, out, system)
    isdefined(Main, :STATES_NONELEMENTARY) || return nothing
    integrand, _, params = prob.args(nothing)
    how = Base.invokelatest(getfield(Main, :STATES_NONELEMENTARY), out, integrand)
    how === nothing && return nothing
    statement_status(get(rows, nonelementary_row(prob.name), nothing), prob.known, integrand, params, how; system)
end
