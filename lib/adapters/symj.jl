# SymJ.jl adapter (pure Julia CAS by J. Verzani, announced October 2026), with
# GruntzLimit.jl for limits and SymJIntegrate.jl for integrals (since 2026-12-05, at the author's request, issue 5:
# RischIntegrate.jl and SymJOSR.jl, the rules of RUBI from OpenSymbolicRules; before, RischIntegrate.jl alone). Operations whose name is not defined in SymJ are marked
# unavailable at load time, so the coverage table reflects the version pinned
# in the manifest rather than this adapter's guesses.
# SymJOSR reads its rules from the OpenSymbolicRules checkout this repository pins (osr/Integration), never from the
# network: a run is reproducible and downloads nothing; its version is recorded with the others (VERSIONS)
let osr = normpath(joinpath(@__DIR__, "..", "..", "osr", "Integration"))
    isdir(osr) || error("SymJ.jl adapter: the pinned OpenSymbolicRules checkout $osr is missing (git submodule update)")
    ENV["SYMJOSR_INTEGRATION_DIR"] = osr
end
using SymJ
import GruntzLimit, RischIntegrate, TermInterface, SymJIntegrate, SymJOSR
import SpecialFunctions, PolyLog, HypergeometricFunctions

const SYSTEM = "SymJ.jl"
const NAMES = (:x, :y, :z, :u, :v, :a, :b, :c, :s, :t, :k, :n, :d, :e, :f, :g, :h, :m, :p, :q, :r, :j, :i, :A, :B, :C, :D, :F, :w)   # the last ones: parameters of bench F
const VAR = Dict{Symbol,Any}(vv => Sym(vv) for vv in NAMES)
VAR[:pi] = Sym(π)
sym(e) = e isa Sym ? e : Sym(e)
gens(f...) = sort!(collect(union(free_symbols.(sym.(f))...)); by = string)
getop(name::Symbol) = isdefined(SymJ, name) ? getfield(SymJ, name) : missing
opt(name::Symbol, f) = getop(name) === missing ? missing : f

function FACTOR(f)
    unit, fs = factor(Poly(f, gens(f)...))
    (Sym(unit), [(Sym(p), m) for (p, m) in fs])
end
_isequation(cc) = cc isa SymJ.Relation && cc.op === :eq
generic(r) = r isa SymJ.Cases ? last(r[findlast(p -> !any(_isequation, p.first), collect(r))]) : r
SOLVE(l, r, x) = generic(solve(sym(l) ~ sym(r), x))
LIMIT(f, x, x0) = GruntzLimit.gruntz_limit(f, x, x0)
SERIES(f, x, nn) = getop(:series)(f, x, 0, nn + 1)   # SymJ's last argument is the order of the O() term
GCD(p, q) = gcd(p, q)
DET(rows) = getop(:det)(Sym[rows[i][j] for i in eachindex(rows), j in eachindex(rows[1])])
function DESOLVE_IVP(eq_lhs, eq_rhs, yname, t, y0)
    # SymJ.dsolve(eq, y(x), ics...) with initial conditions as pairs; returns y(t) ~ solution
    f = getop(:dsolve)
    @syms yy()
    r = f(diff(yy(t), t) ~ eq_rhs(yy(t)), yy(t), yy(0) => y0)
    r isa SymJ.Relation ? r.rhs : r
end

isdefined(Main, :Mapleish) || include(joinpath(@__DIR__, "..", "mapleish.jl"))
# The names the translated integrand may call besides Base (lib/mapleish.jl, JULIA): the special functions of
# SpecialFunctions, which take symbolic arguments, and RischIntegrate's Shi and Chi. Until 2026-11-28 the integrand
# was evaluated in Main, where they are undefined: an UndefVarError of the adapter, and the system never received the
# case (test/integrand_scope.jl).
module IntegrandScope
    using SpecialFunctions
    for name in (:sinhint, :coshint)
        isdefined(Main.RischIntegrate, name) && @eval const $name = getfield(Main.RischIntegrate, $(QuoteNode(name)))
    end
    # (PolyLog.jl's polylogarithm is li, which SymJ extends to symbolic arguments; it has no polylog: bench F cases
    # 631 to 633 were an UndefVarError of the adapter, issue 8)
    isdefined(Main, :PolyLog) && (polylog(s, z) = Main.PolyLog.li(s, z))
    # SymJ's own functions, which Main sees through `using SymJ` (LambertW, bench F cases 634 to 636)
    for name in (:lambertw,)
        isdefined(Main, name) && @eval const $name = getfield(Main, $(QuoteNode(name)))
    end
    # the Fresnel integrals keep their Maple names in the translation; SymJ's are fresnelc and fresnels (bench F
    # cases 613 to 615 were an UndefVarError of the adapter, issue 8)
    for (name, symj) in ((:FresnelC, :fresnelc), (:FresnelS, :fresnels))
        isdefined(Main.SymJ, symj) && @eval const $name = getfield(Main.SymJ, $(QuoteNode(symj)))
    end
end
# the signs of the parameters of an integrand, as Maxima and Sage are told them (assume(a > 0)): SymJIntegrate decides
# the signs of parameter expressions from them instead of answering by cases
function sign_assumptions(integrand, params)
    params === nothing && return nothing
    used = [k for (k, v) in params if k !== :x && v != 0 && occursin(Regex("\\b$k\\b"), integrand) && haskey(VAR, k)]
    # SymJ's symbolic inequalities are Gt and Lt (its > compares numbers)
    isempty(used) ? nothing : Tuple(params[k] > 0 ? SymJ.Gt(VAR[k], 0) : SymJ.Lt(VAR[k], 0) for k in sort!(used; by = string))
end
# bench F: the translated text evaluated as Julia with the symbols bound to the Sym variables, then SymJIntegrate
function INTEGRATE_TEXT(integrand::String, var::String, params = nothing)
    ex = Mapleish.julia_expr(integrand)
    assume = sign_assumptions(integrand, params)
    log_input!("integrate(" * string(ex) * ", " * var * (assume === nothing ? "" : "; assume = $assume") * ")   # SymJIntegrate")
    bindings = Expr(:block, (Expr(:(=), vv, obj) for (vv, obj) in VAR if vv != :pi)...)
    f = Core.eval(IntegrandScope, Expr(:let, bindings, ex))
    assume === nothing ? SymJIntegrate.integrate(sym(f), VAR[Symbol(var)]) :
                         SymJIntegrate.integrate(sym(f), VAR[Symbol(var)]; assume)
end


struct CodegenAnswer
    values::Vector{Any}
    elapsed::Float64
    text::String
end
Base.string(c::CodegenAnswer) = c.text

function sym_from_text(s::String)
    ex = Mapleish.julia_expr(s)
    bindings = Expr(:block, (Expr(:(=), vv, obj) for (vv, obj) in VAR if vv != :pi)...)
    sym(Core.eval(Main, Expr(:let, bindings, ex)))
end
EXPAND_TEXT(s) = expand(sym_from_text(s))
EXPAND_DIFF_TEXT(s, v) = diff(expand(sym_from_text(s)), VAR[Symbol(v)])
SERIES_TEXT(s, v, x0, nn) = isdefined(SymJ, :series) ? SymJ.series(sym_from_text(s), VAR[Symbol(v)], x0, nn) : error("no series in SymJ")
SUBS_TEXT(s, rules) = subs(sym_from_text(s), (VAR[Symbol(l)] => sym_from_text(r) for (l, r) in rules)...)
EVAL_TEXT(s, pt) = N(subs(sym_from_text(s), (VAR[Symbol(k)] => v for (k, v) in pt)...))
function CODEGEN_TEXT(s, vars, points)
    isdefined(SymJ, :lambdify) || error("no lambdify in SymJ")
    f = SymJ.lambdify(sym_from_text(s), [VAR[Symbol(v)] for v in vars])
    vals = Any[]; t0 = time_ns()
    for p in points; push!(vals, Base.invokelatest(f, p...)); end
    CodegenAnswer(vals, (time_ns() - t0) / 1e9, "lambdify: $(length(vals)) calls")
end

const OPS = Dict{Symbol,Any}(
    :integrate_text => INTEGRATE_TEXT,
    :expand_text => EXPAND_TEXT, :expand_diff_text => EXPAND_DIFF_TEXT, :series_text => SERIES_TEXT,
    :subs_text => SUBS_TEXT, :eval_text => EVAL_TEXT, :codegen_text => CODEGEN_TEXT,
    :expand => f -> expand(f),
    :factor => FACTOR,
    :integrate => (f, x) -> SymJIntegrate.integrate(f, x),
    :simplify => f -> simplify(f),
    :solve => SOLVE,
    :diophantine => missing,
    :desolve_ivp => opt(:dsolve, DESOLVE_IVP),
    :laplace => opt(:laplace, (f, t, s) -> getop(:laplace)(f, t, s)),
    :ilaplace => opt(:ilaplace, (F, s, t) -> getop(:ilaplace)(F, s, t)),
    :partfrac => (f, x) -> apart(f, x),
    :limit => LIMIT,
    :series => opt(:series, SERIES),
    :gcd => GCD,
    :resultant => opt(:resultant, (p, q, x) -> getop(:resultant)(p, q, x)),
    :discriminant => opt(:discriminant, (p, x) -> getop(:discriminant)(p, x)),
    :groebner => opt(:groebner, (polys, vars) -> getop(:groebner)(polys, vars...)),   # groebner(F, vars...; order = :lex)
    :det => opt(:det, DET),
    :eigenvals => opt(:eigenvals, rows -> getop(:eigenvals)(Sym[rows[i][j] for i in eachindex(rows), j in eachindex(rows[1])])),
    :ztrans => missing,
    :sum => opt(:summation, (f, k, lo, hi) -> getop(:summation)(f, (k, lo, hi))),
    :ifactor => missing,
    :assume_simplify => missing,
    :trigsimp => f -> simplify(f),
    :cfactor => missing,
)

UNSOLVED(op, out) = out === nothing || (out isa AbstractVector && isempty(out)) || occursin(r"\bSum\(|\bProduct\(|\bIntegral\(", string(out))

# a condition of a SymJ.Cases (a Relation: op, lhs, rhs) at the point: lhs - rhs evaluated, then compared with 0
function relation_holds(c, vals)
    c === true && return true
    c isa SymJ.Relation || return false
    d = try N(subs(sym(c.lhs) - sym(c.rhs), (VAR[vv] => p for (vv, p) in vals if haskey(VAR, vv))...)) catch; nothing end
    d isa Number || return false
    x = real(d)
    op = Symbol(c.op)
    op in (:lt,) ? x < 0 : op in (:le,) ? x <= 0 : op in (:gt,) ? x > 0 : op in (:ge,) ? x >= 0 :
        op in (:eq,) ? iszero(x) : op in (:ne,) ? !iszero(x) : false
end

function EVAL(ex, vals)
    ex isa Number && !(ex isa Sym) && return ex
    ex isa RischIntegrate.IntegralWithRootSums && return ex(vals[Symbol(string(ex.var))])
    if ex isa SymJ.Cases          # an answer by cases on the signs of parameter expressions: the case that holds there
        for (cond, val) in ex.cases
            all(c -> relation_holds(c, vals), cond isa AbstractVector ? cond : [cond]) && return EVAL(val, vals)
        end
        return nothing
    end
    uu = N(subs(sym(ex), (VAR[vv] => p for (vv, p) in vals if haskey(VAR, vv))...))
    uu isa Number ? uu : nothing
end
NTERMS(ex) = ex isa Sym && TermInterface.iscall(ex) && TermInterface.operation(ex) === (+) ?
    length(TermInterface.arguments(ex)) : 1
NFACTORS(ex) = ex isa Sym && TermInterface.iscall(ex) && TermInterface.operation(ex) === (*) ?
    length(TermInterface.arguments(ex)) : 1
IS_EXACT(ex) = occursin("π", string(ex)) && !occursin(r"\d\.\d", string(ex))
CLEARCACHE() = nothing
# warm-up (see symbolics.jl): the compilation of the integration path is paid here, not by the first case
try
    SymJIntegrate.integrate(sym(VAR[:x]^2 + 1), VAR[:x]); SymJIntegrate.integrate(sym(VAR[:x] * sin(VAR[:x])), VAR[:x])
    expand((VAR[:x] + VAR[:y])^3)
catch
end
VERSIONS() = ["SymJ" => string(pkgversion(SymJ)), "GruntzLimit" => string(pkgversion(GruntzLimit)),
              "RischIntegrate" => string(pkgversion(RischIntegrate)), "SymJIntegrate" => string(pkgversion(SymJIntegrate)),
              "SymJOSR" => string(pkgversion(SymJOSR)),
              "SymJOSR rules" => (try string(SymJOSR.rules_version()) catch; "unknown" end)]

function VERIFY_INTEGRAL_COMMAND(answer::String, integrand::String, var::String)
    "simplify(diff(exact_sym_from_text(" * repr(answer) * "),VAR[:" * var * "])-exact_sym_from_text(" * repr(integrand) * "))"
end
function exact_sym_from_text(text::String)
    expr = exact_verify_expr(text)
    bindings = Expr(:block, (Expr(:(=), name, value) for (name, value) in VAR if name != :pi)...)
    sym(Core.eval(Main, Expr(:let, bindings, expr)))
end
function VERIFY_INTEGRAL(answer::String, integrand::String, var::String)
    string(simplify(diff(exact_sym_from_text(answer), VAR[Symbol(var)]) - exact_sym_from_text(integrand)))
end
OPS[:VERIFY_INTEGRAL] = VERIFY_INTEGRAL
