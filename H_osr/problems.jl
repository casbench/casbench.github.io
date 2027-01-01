# Bench H: the integration rules of OpenSymbolicRules v1 as problems
# (H_osr/rules.tsv, converted from osr/Integration/v1/integration.osr.json by
# H_osr/convert.py; see README.md).
#
# Each rule gives one problem: ∫ integrand dx with the rule's parameters at
# the first set of fixed values that satisfies the rule's conditions (plain
# values first, then integer values where the rule asks for integers, then a
# set with negative values). Every adapter maps :integrate_text to
# (integrand::String, var::String, params) -> answer, as in bench F. The check
# is the one of bench F (lib/integration_check.jl); for a rule proved over R
# the answer is also compared with the certified replacement up to a
# constant, and the note says "certified: agree" or "certified: differ".
# An equation among the conditions (m == n - 1) is put into the integrand: equalities.jl.

isdefined(Main, :check_integral) || include(joinpath(@__DIR__, "..", "lib", "integration_check.jl"))
include(joinpath(@__DIR__, "equalities.jl"))

# candidate value sets; the first that satisfies the conditions is used. Every symbol of a rule's integrand
# needs a value in each set: `t` (rubi_3_2_3_r8, r8_nondegenerate, r9) is in no F integrand, so it is added
# here and not to FPARAMS, which bench F and the adapters' sign oracles use. Before 2026-11-25 `t` had no
# value: the conditions were evaluated with the default 1.0 below, but the check and the Sage adapter had no
# value for it (Sage raised "name 't' is not defined" on rubi_3_2_3_r9). Adding it changes no admissibility:
# r8 and r8_nondegenerate fail h*j - g*k == 0 in every set, r9 has no condition on t.
const CANDIDATES = [
    merge(FPARAMS, Dict(:t => 0.75)),
    Dict(:a => 2.0, :b => 3.0, :c => 5.0, :d => 7.0, :e => 1.0, :f => 2.0, :g => 3.0, :h => 5.0, :m => 2.0, :n => 3.0,
         :p => 2.0, :q => 3.0, :r => 2.0, :s => 3.0, :t => 2.0, :k => 2.0, :j => 1.0, :i => 2.0, :A => 2.0, :B => 3.0, :C => 5.0, :D => 1.0, :F => 2.0),
    Dict(:a => 2.0, :b => 3.0, :c => 5.0, :d => 7.0, :e => 1.0, :f => 2.0, :g => 3.0, :h => 5.0, :m => -2.0, :n => 2.0,
         :p => -3.0, :q => 1.0, :r => 2.0, :s => 3.0, :t => 2.0, :k => 2.0, :j => 1.0, :i => 2.0, :A => 2.0, :B => 3.0, :C => 5.0, :D => 1.0, :F => 2.0),
    Dict(:a => 1.7, :b => 0.6, :c => 2.3, :d => 1.1, :e => 0.7, :f => 1.3, :g => 0.9, :h => 1.9, :m => 2.0, :n => 2.0,
         :p => 0.5, :q => 1.5, :r => 2.1, :s => 1.9, :t => 0.75, :k => 2.0, :j => 0.35, :i => 0.65, :A => 1.4, :B => 0.9, :C => 2.2, :D => 0.5, :F => 1.6),
]

function read_rules()
    rows = NamedTuple[]
    for line in eachline(joinpath(@__DIR__, "rules.tsv"))
        (startswith(line, "#") || startswith(line, "id\t")) && continue
        f = split(line, '\t')
        length(f) == 9 || continue
        push!(rows, (id = String(f[1]), legacy = String(f[2]), real = String(f[3]), complex = String(f[4]),
                     variables = Symbol.(split(f[5])), integrand = String(f[6]), result = String(f[7]),
                     conditions = String(f[8]), description = String(f[9])))
    end
    rows
end

# evaluate the condition text with the parameters bound to the candidate values
function satisfies(conditions::String, vals::Dict{Symbol,Float64}, variables)
    conditions == "true" && return true
    ex = Meta.parse(conditions)
    bindings = Expr(:block, (Expr(:(=), v, get(vals, v, 1.0)) for v in variables if v != :x)...)
    try
        Core.eval(Main, Expr(:let, bindings, ex)) === true
    catch
        false
    end
end

function choose_values(rule)
    for cand in CANDIDATES
        satisfies(rule.conditions, cand, rule.variables) && return Dict{Symbol,Float64}(v => cand[v] for v in rule.variables if v != :x && haskey(cand, v))
    end
    nothing
end

# the second set of parameter values of a rule (lib/integration_check.jl, reversed_params): the rule's own values in
# reverse order among the parameters of one sign; if that breaks the rule's conditions, the same with the values that
# are integers kept (a condition often asks for an integer exponent); else none (the note says so)
function second_values(rule, params)
    own = Dict{Symbol,Float64}(v => params[v] for v in rule.variables if v != :x && haskey(params, v))
    integer_kept = reversed_params(Dict(k => v for (k, v) in own if !isinteger(v)))
    for cand in (reversed_params(own), merge(own, integer_kept))
        cand = with_eliminated(rule, cand)
        (cand === nothing || cand == own) && continue
        satisfies(rule.conditions, cand, rule.variables) && return merge(params, cand)
    end
    nothing
end

# the first set with each negative integer exponent moved up by 1/2, if the rule admits that; for an answer that has no
# value at the first set (lib/integration_check.jl, check_general_set). Of the sets above only the third has negative
# exponents, all of them integers, so a rule that asks for m < -1 was tried at m = -2 alone.
function general_values(rule, params)
    moved = Dict{Symbol,Float64}(k => params[k] + 0.5 for k in (:m, :n, :p, :q)
                                 if k in rule.variables && haskey(params, k) && params[k] < 0 && isinteger(params[k]))
    isempty(moved) && return nothing
    cand = with_eliminated(rule, merge(params, moved))
    cand === nothing && return nothing
    satisfies(rule.conditions, cand, rule.variables) ? cand : nothing
end

const SOURCE_RULES = read_rules()
# a rule without admissible values is no problem below and keeps its text
const RULES = [choose_values(r) === nothing ? (; r..., eliminated = Tuple{Symbol,String}[]) : eliminate_equalities(r)
               for r in SOURCE_RULES]
const PROBLEMS = NamedTuple[]
let skipped = 0
    for r in RULES
        vals = choose_values(r)
        if vals === nothing
            skipped += 1
            continue
        end
        vals = something(with_eliminated(r, vals), vals)
        params = merge(Dict{Symbol,Float64}(FPARAMS), vals)        # every parameter symbol has a value; the rule's own first
        params2 = second_values(r, params)
        params3 = general_values(r, params)
        certified = r.real == "proved" ? r.result : nothing
        sample = analytic_complex_sample(r.integrand, params) ? FCOMPLEX_POINT : nothing
        push!(PROBLEMS, (name = r.id * " " * first(r.integrand, 70), op = :integrate_text,
                         args = V -> (r.integrand, "x", params),
                         real_points = FPOINTS,
                         complex_point = sample,
                         known = r.result,         # the antiderivative that the source gives (lib/nonelementary.jl)
                         params2 = params2,
                         params3 = params3,
                         check = o -> check_general_set(check_two_sets(o, r.integrand, ""; params = params, params2 = params2,
                                                     certified = certified, real_points = FPOINTS,
                                                     complex_point = sample),
                                                        o, r.integrand, ""; params = params, params3 = params3, certified = certified),
                         note = "int " * first(r.integrand, 100) * " dx; R: " * r.real * ", C: " * r.complex * "; " *
                                join(["$k=$(v)" for (k, v) in sort!(collect(vals); by = kv -> string(kv[1]))], " ") *
                                (params2 === nothing ? "; no admissible second set" : "; second set " *
                                 join(["$k=$(params2[k])" for k in sort!(collect(keys(vals)); by = string)], " ")) *
                                join("; $s = $v by the rule's condition" for (s, v) in r.eliminated) *
                                "; " * r.legacy * (sample === nothing ? "; no complex analyticity asserted" : "; complex sample $sample (local syntax, poles and principal cuts screened at stencil)"),
                         accept_unsolved = false))
    end
    @info "bench H: $(length(PROBLEMS)) rules with admissible values, $skipped without"
end
