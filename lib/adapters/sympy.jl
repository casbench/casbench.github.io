# SymPy adapter, through SymPyPythonCall.jl (PythonCall, no PyCall).
using SymPyPythonCall
const S = SymPyPythonCall.sympy

const SYSTEM = isdefined(Main, :SYMPY_INTERFACE_OF) ? SYMPY_INTERFACE_OF : "SymPy"      # Bela: see bela.jl
@syms x y z u v a b c s t k n
@syms d e f g h m p q r j i A B C D F w   # the parameters of bench F, w for bench I
const VAR = Dict{Symbol,Any}(:x => x, :y => y, :z => z, :u => u, :v => v, :a => a, :b => b, :c => c,
                             :s => s, :t => t, :k => k, :n => n)
VAR[:pi] = SymPyPythonCall.PI
for (vv, obj) in (:d => d, :e => e, :f => f, :g => g, :h => h, :m => m, :p => p, :q => q, :r => r, :j => j, :i => i,
                  :A => A, :B => B, :C => C, :D => D, :F => F, :w => w)
    VAR[vv] = obj
end
isdefined(Main, :Mapleish) || include(joinpath(@__DIR__, "..", "mapleish.jl"))
# bench F: sympify the translated text (symbols by name are equal to the @syms ones), then integrate
function INTEGRATE_TEXT(integrand::String, var::String, params = nothing)
    text = Mapleish.translate(integrand, :sympy)
    log_input!("integrate(" * text * ", " * var * ")")
    f, x = S.sympify(text), S.Symbol(var)
    F = S.integrate(f, x)
    # returned whole and unevaluated: whether the system can prove that there is no elementary antiderivative, in the
    # time that the case has left
    PyC.pyisinstance(getfield(F, :o), S.o.Integral) || return F
    proof = prove_nonelementary(getfield(f, :o), getfield(x, :o))
    log_input!("risch_integrate(" * text * ", " * var * ")")
    PyC.pyis(proof, PyC.pybuiltins.None) ? F : Sym(proof)
end
toint(m) = Int(N(m))
# exact rationals must enter SymPy as Sym ratios, not Julia Rationals
sx(e) = e isa Rational ? Sym(numerator(e)) / Sym(denominator(e)) : e

FACTOR(f) = ((uu, fs) = S.factor_list(f); (uu, [(g, toint(m)) for (g, m) in fs]))
SOLVE(l, r, x) = solve(sx(l) - sx(r), x)   # Eq(cos(x), 1/2) overflowed the stack in SymPyPythonCall 0.5
function DIOPHANTINE(lhs, rhs, u, v, k)
    # diophantine returns a set with one tuple (u, v) in a parameter t_0; through
    # SymPyPythonCall, collect flattens that single tuple into its two components
    parts = collect(S.diophantine(lhs - rhs))
    length(parts) == 2 || error("unexpected diophantine result: $parts")
    # the Python set has no order, so the component that belongs to u is the one
    # for which the equation holds identically
    ue, ve = parts[1], parts[2]
    Bool(S.expand(subs(lhs, u => ue, v => ve) - rhs) == 0) || ((ue, ve) = (parts[2], parts[1]))
    fs = free_symbols(ue + ve)
    param = first(filter(q -> !(q in (u, v)), collect(fs)))
    # rename SymPy's parameter t_0 to the problem's k so that the check can substitute it
    (subs(ue, param => k), subs(ve, param => k), k)
end
function DESOLVE_IVP(eq_lhs, eq_rhs, yname, t, y0)
    f = SymFunction(yname)
    sol = S.dsolve(Eq(f(t).diff(t), eq_rhs(f(t))), f(t); ics = Dict(f(0) => y0))
    sol.rhs
end
LAPLACE(f, t, s) = S.laplace_transform(f, t, s; noconds = true)
ILAPLACE(F, s, t) = S.inverse_laplace_transform(F, s, t)
LIMIT(f, x, x0) = limit(f, x => (x0 isa Real && isinf(x0) ? (x0 > 0 ? oo : -oo) : x0))
SERIES(f, x, nn) = S.series(f, x, 0, nn + 1).removeO()
GCD(p, q) = S.gcd(p, q)
RESULTANT(p, q, x) = S.resultant(p, q, x)
DISCRIMINANT(p, x) = S.discriminant(p, x)
GROEBNER(polys, vars) = collect(S.groebner(polys, vars...; order = "lex").exprs)
DET(rows) = S.Matrix([rows[i][j] for i in eachindex(rows), j in eachindex(rows[1])]).det()
EIGENVALS(rows) = collect(keys(S.Matrix([rows[i][j] for i in eachindex(rows), j in eachindex(rows[1])]).eigenvals()))
SUM(f, k, lo, hi) = S.summation(f, (k, lo, hi))
# plain integers: `Int` of a SymPy integer raises, so the check could not read the exponents
IFACTOR(nn) = [parse(BigInt, string(p)) => parse(Int, string(e)) for (p, e) in S.factorint(Sym(nn))]
function ASSUME_SIMPLIFY(expr, x)
    xp = S.symbols("x"; positive = true)
    simplify(subs(expr, x => xp))
end
PARTFRAC(f, x) = apart(f, x)

const PyC = SymPyPythonCall.PythonCall
const substitute_functions = PyC.pyexec(@NamedTuple{substitute_functions}, """
from sympy import Function, Lambda, Symbol, sympify
def substitute_functions(expr, texts):
    x = Symbol("x")
    for name, text in texts.items():
        expr = expr.replace(Function(name), Lambda(x, sympify(text)))
    return expr.doit()
""", @__MODULE__).substitute_functions
# The documentation of SymPy's risch_integrate: "If this function returns an unevaluated Integral in the result, it means
# that it has proven that integral to be nonelementary", and it is a NonElementaryIntegral then; what the algorithm
# doesn't cover raises NotImplementedError, and is no statement. The same call for Bela, which has SymPy's interface.
const prove_nonelementary = PyC.pyexec(@NamedTuple{prove_nonelementary}, """
from sympy.integrals.risch import NonElementaryIntegral, risch_integrate
def prove_nonelementary(f, x):
    try:
        F = risch_integrate(f, x)
    except Exception:
        return None
    return F if isinstance(F, NonElementaryIntegral) else None
""", @__MODULE__).prove_nonelementary
const NonElementaryIntegral = PyC.pyimport("sympy.integrals.risch").NonElementaryIntegral
STATES_NONELEMENTARY(out, integrand) = out isa Sym && PyC.pyisinstance(getfield(out, :o), NonElementaryIntegral) ?
    "risch_integrate returned a NonElementaryIntegral" : nothing
# reduced Gröbner basis (grevlex) of polynomials given as strings; p == 0 for Q, else GF(p)
isdefined(Main, :Poly) || include(joinpath(@__DIR__, "..", "poly.jl"))
# a polynomial string with its rational coefficients reduced modulo p (SymPy's modulus= wants integers)
function modp_string(s::String, vars::Vector{String}, p::Int)
    f = Poly.parse_poly(s, vars)
    terms = String[]
    for (m, c) in f
        mono = join(("$(vars[i])^$(m[i])" for i in eachindex(m) if m[i] > 0), "*")
        push!(terms, string(Poly.modp(c, p), isempty(mono) ? "" : "*" * mono))
    end
    isempty(terms) ? "0" : join(terms, "+")
end
function GROEBNER(polys::Vector{String}, vars::Vector{String}, p::Int)
    syms = [S.Symbol(v) for v in vars]
    F = [S.sympify(p == 0 ? replace(s, "//" => "/") : modp_string(s, vars, p)) for s in polys]
    G = p == 0 ? S.groebner(F, syms...; order = "grevlex") : S.groebner(F, syms...; order = "grevlex", modulus = p)
    go = getfield(G, :o)
    n = PyC.pyconvert(Int, PyC.pylen(go))
    [PyC.pyconvert(String, PyC.pystr(go.exprs[i])) for i in 0:n-1]
end


struct CodegenAnswer
    values::Vector{Any}
    elapsed::Float64
    text::String
end
Base.string(c::CodegenAnswer) = c.text

stext(s::String) = (t = Mapleish.translate(s, :sympy); log_input!(t); S.sympify(t))
EXPAND_TEXT(s) = S.expand(stext(s))
EXPAND_DIFF_TEXT(s, v) = S.diff(S.expand(stext(s)), S.Symbol(v))
SERIES_TEXT(s, v, x0, nn) = S.series(stext(s), S.Symbol(v), x0, nn + 1).removeO()
SUBS_TEXT(s, rules) = stext(s).subs(Dict(S.Symbol(l) => stext(r) for (l, r) in rules))
EVAL_TEXT(s, pt) = N(stext(s).subs(Dict(S.Symbol(k) => v for (k, v) in pt)))
# compiled and called from Python, as a SymPy user does: lambdify looks at its caller's Python frame, which a call from
# Julia does not have, and a function returned to Julia is wrapped in a Sym, whose call is a substitution
const lambdify_calls = PyC.pyexec(@NamedTuple{lambdify_calls}, """
from time import perf_counter
from sympy import lambdify
def lambdify_calls(variables, expr, points):
    f = lambdify(variables, expr, modules="math")
    start = perf_counter()
    values = [f(*p) for p in points]
    return values, perf_counter() - start
""", @__MODULE__).lambdify_calls
function CODEGEN_TEXT(s, vars, points)
    pyvars = PyC.pylist([getfield(S.Symbol(v), :o) for v in vars])
    pypoints = PyC.pylist([PyC.pytuple(p) for p in points])
    values, elapsed = lambdify_calls(pyvars, getfield(stext(s), :o), pypoints)
    vals = PyC.pyconvert(Vector{Float64}, values)
    CodegenAnswer(vals, PyC.pyconvert(Float64, elapsed), "lambdify: $(length(vals)) calls")
end

const OPS = Dict{Symbol,Any}(
    :groebner => GROEBNER,
    :expand_text => EXPAND_TEXT, :expand_diff_text => EXPAND_DIFF_TEXT, :series_text => SERIES_TEXT,
    :subs_text => SUBS_TEXT, :eval_text => EVAL_TEXT, :codegen_text => CODEGEN_TEXT,
    :integrate_text => INTEGRATE_TEXT,
    :expand => f -> expand(f),
    :factor => FACTOR,
    :integrate => (f, x) -> integrate(f, x),
    :simplify => f -> simplify(f),
    :solve => SOLVE,
    :diophantine => DIOPHANTINE,
    :desolve_ivp => DESOLVE_IVP,
    :laplace => LAPLACE,
    :ilaplace => ILAPLACE,
    :partfrac => PARTFRAC,
    :limit => LIMIT,
    :series => SERIES,
    :gcd => GCD,
    :resultant => RESULTANT,
    :discriminant => DISCRIMINANT,
    :groebner => GROEBNER,
    :det => DET,
    :eigenvals => EIGENVALS,
    :ztrans => missing,            # SymPy has no Z-transform
    :sum => SUM,
    :ifactor => IFACTOR,
    :assume_simplify => ASSUME_SIMPLIFY,
    :trigsimp => f -> S.trigsimp(f),
    :cfactor => f -> S.factor(f; extension = S.I),
)

function UNSOLVED(op, out)
    str = string(out)
    occursin(r"Integral\(|Limit\(|zoo|AccumBounds|Transform\(|\bSum\(|\bProduct\(|\+ O\(", str) && return true
    # a value left as polylog(2, 1/2) is not evaluated, but an antiderivative in polylogarithms is an answer
    op in (:integrate, :integrate_text) || !occursin("polylog(", str) || return true
    out isa AbstractVector && isempty(out) && return true
    false
end

# the expression with every value of `vals` put in by one call of SymPy's subs, which orders them itself: put in one by
# one in the order of a Julia Dict, a number beside symbols still free can make an intermediate expression that takes
# far longer than the whole (Bela, bench F case 191: 13 s a point for 0.03 s). Integer values are integers (a Piecewise
# on re(n) needs it); with `exact` the others are the rational numbers their decimals are, 17/10 for 1.7.
function at_values(ex, vals; exact = false)
    value(p) = p isa AbstractFloat && isinteger(p) && abs(p) < 1e15 ? Int(p) :
               exact && p isa Real ? getfield(S.Rational(string(p)), :o) : p
    table = PyC.pydict()
    for (vv, p) in vals
        haskey(VAR, vv) && (table[getfield(VAR[vv], :o)] = value(p))
    end
    o = getfield(ex, :o)
    PyC.pylen(table) == 0 || (o = o.subs(table))
    # the functions of the check put in for the undefined f and g (lib/mapleish.jl, stand_in), and their derivatives taken
    if haskey(vals, Mapleish.FUNCTIONS)
        choice = Int(vals[Mapleish.FUNCTIONS])
        o = substitute_functions(o, PyC.pydict(f => Mapleish.stand_in(f, choice, :sympy) for f in ("f", "g")))
    end
    Sym(o)
end
function EVAL(ex, vals)
    ex isa Sym || return ex isa Number ? ex : nothing
    if haskey(vals, Mapleish.FUNCTIONS)       # first the functions of x and their derivatives, then the point
        ex = at_values(ex, Dict(k => v for (k, v) in vals if k !== :x))
        vals = Dict(:x => vals[:x])
    end
    uu = N(at_values(ex, vals))
    uu isa Number && !(uu isa Sym) ? uu : nothing
end
# the difference quotient of an answer at a real point with 20 digits, for an answer whose Float64 values cancel
# (lib/integration_check.jl, precise_derivative): SymPy's evalf works with as many digits as the difference needs, up
# to 2000, and raises if that isn't enough
function EVAL_DERIVATIVE(ex, pt, h)
    ex isa Sym && all(p -> p isa Real, values(pt)) || return nothing
    F = at_values(ex, Dict(k => v for (k, v) in pt if k !== :x); exact = true)
    at(x) = at_values(F, Dict(:x => x); exact = true)
    d = getfield((at(pt[:x] + h) - at(pt[:x] - h)) / (2 * S.Rational(string(h))), :o)
    N(Sym(d.evalf(20; maxn = 2000, strict = true)))
end
# Decimal evaluation is outside the measured call and never passes through
# a binary Float64. Existing inexact answers cannot establish 80 digits.
function EVAL_HIGH_PRECISION(ex, digits::Int, at)
    ex isa AbstractFloat && return nothing
    ex isa Integer && return BigFloat(ex)
    ex isa Sym || return nothing
    try
        Bool(getfield(ex.has(S.Float), :o)) && return nothing
        value = at === nothing ? ex : subs(ex, VAR[:x] => Sym(numerator(at)) / Sym(denominator(at)))
        parse(BigFloat, string(S.N(value, digits)))
    catch
        nothing
    end
end
NTERMS(ex) = ex isa Sym && Bool(ex.is_Add) ? length(ex.args) : 1
NFACTORS(ex) = ex isa Sym && Bool(ex.is_Mul) ? length(ex.args) : 1
IS_EXACT(ex) = occursin("pi", string(ex)) && !occursin(r"\d\.\d", string(ex))
CLEARCACHE() = S.core.cache.clear_cache()
VERSIONS() = ["SymPy" => string(S.__version__), "SymPyPythonCall" => string(pkgversion(SymPyPythonCall))]

function VERIFY_INTEGRAL_COMMAND(answer::String, integrand::String, var::String)
    f = Mapleish.translate(integrand, :sympy)
    a = replace(answer, "^" => "**")
    "simplify(diff(sympify(" * repr(a) * "),Symbol(" * repr(var) * "))-sympify(" * repr(f) * "))"
end
function VERIFY_INTEGRAL(answer::String, integrand::String, var::String)
    f = Mapleish.translate(integrand, :sympy)
    a = replace(answer, "^" => "**")
    string(S.simplify(S.diff(S.sympify(a), S.Symbol(var)) - S.sympify(f)))
end
OPS[:VERIFY_INTEGRAL] = VERIFY_INTEGRAL
