# The Maple-like syntax of the 12000.org test files (bench F): translation to
# the input syntax of each system, numeric evaluation in plain Julia (the
# system-neutral side of the check), and a leaf count (the size measure of
# the A/B grades of those tests).
#
# The test files write `^`, `sqrt`, `exp`, `log`/`ln`, `arctan`, `arcsinh`,
# `Pi`, `I`, `GAMMA`, `polylog(n,z)`, `EllipticF(z,m)`, `hypergeom([..],[..],z)`.
# Free symbols are single letters (a, b, c, d, e, f, g, h, m, n, p, q, ...,
# A, B, C, D, F) and the variable is x; `e` is a symbol, not Euler's number.
# f(x) and g(x) are undefined functions, Derivative(k)(f)(x) the k-th
# derivative of one (section 8.10 of the tests, see UNDEFINED below).

module Mapleish

export translate, leaf_count, julia_expr, make_evaluator, undefined_functions, symbolic_orders, uses_parameter,
       stand_in, FUNCTIONS

# function renames per dialect; a function absent from a dialect's table keeps its name
const JULIA = Dict("arctan" => "atan", "arcsin" => "asin", "arccos" => "acos", "arccot" => "acot", "arcsec" => "asec",
                   "arccsc" => "acsc", "arctanh" => "atanh", "arcsinh" => "asinh", "arccosh" => "acosh", "arccoth" => "acoth",
                   "arcsech" => "asech", "arccsch" => "acsch", "ln" => "log", "GAMMA" => "gamma", "Zeta" => "zeta",
                   "Ei" => "expinti", "Si" => "sinint", "Ci" => "cosint", "erf" => "erf", "erfc" => "erfc", "erfi" => "erfi",
                   "LambertW" => "lambertw", "Shi" => "sinhint", "Chi" => "coshint",
                   "HurwitzZeta" => "zeta", "ExpIntegralE" => "expint")
const GIAC = Dict("arctan" => "atan", "arcsin" => "asin", "arccos" => "acos", "arccot" => "acot", "arcsec" => "asec",
                  "arccsc" => "acsc", "arctanh" => "atanh", "arcsinh" => "asinh", "arccosh" => "acosh", "arccoth" => "acoth",
                  "arcsech" => "asech", "arccsch" => "acsch", "log" => "ln", "GAMMA" => "Gamma", "polylog" => "polylog",
                  "LambertW" => "LambertW", "Ei" => "Ei", "Si" => "Si", "Ci" => "Ci")
const SYMPY = Dict("arctan" => "atan", "arcsin" => "asin", "arccos" => "acos", "arccot" => "acot", "arcsec" => "asec",
                   "arccsc" => "acsc", "arctanh" => "atanh", "arcsinh" => "asinh", "arccosh" => "acosh", "arccoth" => "acoth",
                   "arcsech" => "asech", "arccsch" => "acsch", "ln" => "log", "GAMMA" => "gamma", "Zeta" => "zeta",
                   "FresnelC" => "fresnelc", "FresnelS" => "fresnels", "EllipticF" => "elliptic_f", "EllipticE" => "elliptic_e",
                   "EllipticPi" => "elliptic_pi", "hypergeom" => "hyper", "HurwitzZeta" => "zeta", "ExpIntegralE" => "expint")
const MAXIMA = Dict("arctan" => "atan", "arcsin" => "asin", "arccos" => "acos", "arccot" => "acot", "arcsec" => "asec",
                    "arccsc" => "acsc", "arctanh" => "atanh", "arcsinh" => "asinh", "arccosh" => "acosh", "arccoth" => "acoth",
                    "arcsech" => "asech", "arccsch" => "acsch", "ln" => "log", "GAMMA" => "gamma", "Zeta" => "zeta",
                    "Ei" => "expintegral_ei", "Si" => "expintegral_si", "Ci" => "expintegral_ci", "Shi" => "expintegral_shi",
                    "Chi" => "expintegral_chi", "LambertW" => "lambert_w", "polylog" => "li", "ExpIntegralE" => "expintegral_e")
const FRICAS = Dict("arctan" => "atan", "arcsin" => "asin", "arccos" => "acos", "arccot" => "acot", "arcsec" => "asec",
                    "arccsc" => "acsc", "arctanh" => "atanh", "arcsinh" => "asinh", "arccosh" => "acosh", "arccoth" => "acoth",
                    "arcsech" => "asech", "arccsch" => "acsch", "ln" => "log", "GAMMA" => "Gamma", "Ei" => "Ei", "Si" => "Si",
                    "Ci" => "Ci", "Shi" => "Shi", "Chi" => "Chi", "polylog" => "polylog", "erf" => "erf", "erfi" => "erfi")
const SAGE = Dict("ln" => "log", "GAMMA" => "gamma", "Zeta" => "zeta", "Ei" => "Ei", "Si" => "sin_integral", "Ci" => "cos_integral",
                  "Shi" => "sinh_integral", "Chi" => "cosh_integral", "LambertW" => "lambert_w", "FresnelC" => "fresnel_cos",
                  "FresnelS" => "fresnel_sin", "EllipticF" => "elliptic_f", "EllipticE" => "elliptic_e", "EllipticPi" => "elliptic_pi",
                  "hypergeom" => "hypergeometric", "polylog" => "polylog", "HurwitzZeta" => "hurwitz_zeta",
                  "ExpIntegralE" => "exp_integral_e")
# RSSN (the Rust CAS, 2026-12-05): ^ for powers, ln for the natural logarithm (its log takes a base: log(b, x))
const RSSN = Dict("arctan" => "atan", "arcsin" => "asin", "arccos" => "acos", "arccot" => "acot", "arcsec" => "asec",
                  "arccsc" => "acsc", "arctanh" => "atanh", "arcsinh" => "asinh", "arccosh" => "acosh", "arccoth" => "acoth",
                  "arcsech" => "asech", "arccsch" => "acsch", "log" => "ln", "GAMMA" => "gamma", "Zeta" => "zeta")
const TABLES = Dict(:julia => JULIA, :giac => GIAC, :sympy => SYMPY, :maxima => MAXIMA, :fricas => FRICAS, :sage => SAGE,
                    :rssn => RSSN)
# constants per dialect
const CONSTS = Dict(:julia => Dict("Pi" => "pi", "I" => "im"), :giac => Dict("Pi" => "pi", "I" => "i"),
                    :sympy => Dict("Pi" => "pi", "I" => "I"), :maxima => Dict("Pi" => "%pi", "I" => "%i"),
                    :fricas => Dict("Pi" => "%pi", "I" => "%i"), :sage => Dict("Pi" => "pi", "I" => "I"), :rssn => Dict("Pi" => "pi", "I" => "I"))
# functions the test files use whose meaning is not a plain function call (abstract functions, held forms)
# (f, g, and Derivative reach this list only where rewrite_undefined has left them: not applied to x)
const UNSUPPORTED = ("Derivative", "Unintegrable", "CannotIntegrate", "RootSum", "AppellF1", "HypergeometricPFQ", "f", "g",
                     "ZetaDerivative")
# Maple's multi-argument forms, rewritten by arity before the renames (see rewrite_arity): Zeta(0,s,a) is the Hurwitz
# zeta function and Ei(n,z) the generalized exponential integral E_n(z). Each target was checked numerically in the
# system on 2026-11-26 (zeta(2,1.7) = 0.793232830163998, E_2(0.6) = 0.276183934180385); a system without the
# function gets no translation: Giac's two-argument Zeta is not Hurwitz's, Maxima has no Hurwitz zeta, FriCAS
# has neither. Giac's E_n is Ei(z,n), its arguments in the other order. Before 2026-11-26 these forms were
# passed with Maple's arguments and every system rejected or misread them (bench F cases 616, 617, 628 to 630).
# GAMMA(a,z) is the upper incomplete gamma function: uppergamma(a,z) in SymPy, whose gamma takes one argument and
# raised a TypeError (bench F cases 625 to 627). The other systems get their names from the tables, as before.
const NO_TRANSLATION = Dict(:giac => ("HurwitzZeta",), :maxima => ("HurwitzZeta",), :fricas => ("HurwitzZeta", "ExpIntegralE"))

# the arguments of the call whose opening parenthesis is at index `open`, and the index of its closing one
function call_args(s::AbstractString, open::Int)
    depth = 0; args = String[]; start = nextind(s, open); i = open
    while true
        i = nextind(s, i)
        i > lastindex(s) && error("unbalanced parentheses in $s")
        c = s[i]
        if c in ('(', '[')
            depth += 1
        elseif c in (')', ']')
            if depth == 0
                push!(args, strip(s[start:prevind(s, i)]))
                return args, i
            end
            depth -= 1
        elseif c == ',' && depth == 0
            push!(args, strip(s[start:prevind(s, i)])); start = nextind(s, i)
        end
    end
end

"""
    rewrite_arity(s, dialect) -> String

Maple's Zeta(n, s, a) and Ei(n, z) as HurwitzZeta(s, a) (n = 0), ZetaDerivative (n > 0, unsupported) and
ExpIntegralE(n, z), or Ei(z, n) for Giac, and GAMMA(a, z) as uppergamma(a, z) for SymPy; the one-argument forms
are kept.
"""
function rewrite_arity(s::AbstractString, dialect::Symbol)
    out = IOBuffer(); i = firstindex(s)
    while i <= lastindex(s)
        m = match(r"\b(Zeta|Ei|GAMMA)\s*\(", s, i)
        m === nothing && (print(out, s[i:end]); break)
        open = m.offset + length(m.match) - 1
        args, close = call_args(s, open)
        args = [rewrite_arity(a, dialect) for a in args]
        print(out, s[i:prevind(s, m.offset)])
        if m[1] == "Zeta" && length(args) == 3
            print(out, args[1] == "0" ? "HurwitzZeta($(args[2]),$(args[3]))" : "ZetaDerivative($(join(args, ",")))")
        elseif m[1] == "Ei" && length(args) == 2
            print(out, dialect == :giac ? "Ei($(args[2]),$(args[1]))" : "ExpIntegralE($(args[1]),$(args[2]))")
        elseif m[1] == "GAMMA" && length(args) == 2 && dialect == :sympy
            print(out, "uppergamma($(args[1]),$(args[2]))")
        else
            print(out, m[1], "(", join(args, ","), ")")
        end
        i = nextind(s, close)
    end
    String(take!(out))
end

# ---- undefined functions -------------------------------------------------------------------------------------------
# f(x), g(x), and their derivatives. A dialect listed here gives the system its own undefined function and derivative; the
# others have no translation: their systems have no undefined functions, or the adapter's author couldn't try them.
# Second entry: whether the system takes a symbol as the order of a derivative. Giac 2.1 and SageMath 10.10 return 0 for
# diff(f(x),x,m) and FriCAS 1.4 has no such operation, so an integrand with one is not given to them.
const UNDEFINED = Dict(
    :sympy => ((f, k) -> k == "0" ? "$f(x)" : "Derivative($f(x),(x,$k))", true),
    :maxima => ((f, k) -> k == "0" ? "$f(x)" : "'diff($f(x),x,$k)", true),
    :sage => ((f, k) -> k == "0" ? "$f(x)" : "diff($f(x),x,$k)", false),
    :fricas => ((f, k) -> k == "0" ? "$f(x)" : "D($f(x),x,$k)", false),
    :giac => ((f, k) -> k == "0" ? "$f(x)" : "diff($f(x),x,$k)", false),
    # the plain-Julia side of the check: the k-th derivative of a stand-in, see `stand_in`
    :check => ((f, k) -> "stand_in_value(\"$f\",$k,x,$FUNCTIONS)", true))

# f(x) or Derivative(k)(f)(x), as (the range in s, the function, the order as text)
function undefined_calls(s::AbstractString)
    out = Tuple{UnitRange{Int},String,String}[]
    i = firstindex(s)
    while i <= lastindex(s)
        m = match(r"\b(?:(Derivative)\s*\(|([fg])\s*\(\s*x\s*\))", s, i)
        m === nothing && break
        stop = m.offset + ncodeunits(m.match) - 1
        if m[1] === nothing
            push!(out, (m.offset:stop, m[2], "0"))
        else
            args, close = call_args(s, stop)
            t = match(r"^\s*\(\s*([fg])\s*\)\s*\(\s*x\s*\)", SubString(s, nextind(s, close)))
            (length(args) == 1 && t !== nothing) || error("unsupported function Derivative")
            stop = close + ncodeunits(t.match)
            push!(out, (m.offset:stop, t[1], replace(args[1], " " => "")))
        end
        i = nextind(s, stop)
    end
    out
end

"""
    undefined_functions(s), symbolic_orders(s)

The undefined functions in an integrand ("f", "g"), and the parameters in the orders of their derivatives.
"""
undefined_functions(s::AbstractString) = sort!(unique(c[2] for c in undefined_calls(s)))
symbolic_orders(s::AbstractString) =
    sort!(unique(Symbol(m.match) for c in undefined_calls(s) for m in eachmatch(r"[A-Za-z]+", c[3])); by = string)

# The undefined functions written with `write(f, k)`. Derivative(-2)(f) is the function whose second derivative is f. No system
# has a notation for it, and since f is undefined it is an undefined function just as well: where the lowest order of
# a function is negative, the system gets that antiderivative as its f, and the other orders count from there
# (cos(a+b*x)*Derivative(-2)(f)(x) is given as cos(a+b*x)*f(x)). The answer is read in the same way.
function rewrite_undefined(s::AbstractString, write)
    calls = undefined_calls(s)
    isempty(calls) && return s
    lowest = Dict{String,Int}()
    for (_, f, k) in calls
        n = tryparse(Int, k)
        n === nothing || (lowest[f] = min(get(lowest, f, 0), n))
    end
    out = IOBuffer(); i = firstindex(s)
    for (r, f, k) in calls
        print(out, s[i:prevind(s, first(r))])
        low = get(lowest, f, 0)
        n = tryparse(Int, k)
        n === nothing && low < 0 && error("unsupported function Derivative: a symbol and a negative number as orders of $f")
        print(out, write(f, n === nothing ? k : string(n - low)))
        i = nextind(s, last(r))
    end
    print(out, s[i:end])
    String(take!(out))
end

# The functions put in for f and g when an answer is checked: constant + A e^(p x) + B sin(q x), whose derivatives of every
# order are known in closed form, real, smooth, and with different derivatives of every order. There are two choices:
# the check's first set of parameter values goes with the first, its second set with the second
# (the entry FUNCTIONS of a set), and an answer must be right with both. An answer that takes f for a constant, drops
# a derivative, or holds for one f by chance fails.
const FUNCTIONS = :functions_
const STAND_INS = (Dict("f" => (2 // 1, (3 // 2, 1 // 2), (1 // 1, 3 // 2)), "g" => (1 // 2, (1 // 1, -1 // 2), (1 // 3, 2 // 1))),
                   Dict("f" => (1 // 1, (2 // 1, -2 // 3), (1 // 2, 5 // 2)), "g" => (1 // 1, (1 // 4, 1 // 1), (1 // 2, 1 // 1))))
"""
    stand_in(f, choice, dialect) -> String

The function put in for the undefined function `f` ("f" or "g"), as an expression in x.
"""
function stand_in(f::AbstractString, choice::Integer, dialect::Symbol)
    c, (A, p), (B, q) = STAND_INS[choice][f]
    r(v) = "($(numerator(v))/$(denominator(v)))"
    translate("$(r(c))+$(r(A))*exp($(r(p))*x)+$(r(B))*sin($(r(q))*x)", dialect)
end

"""
    uses_parameter(k, integrand) -> Bool

Whether the letter `k` occurs in the integrand as a parameter: f and g in f(x) and Derivative(m)(g)(x) are not
parameters, the order m is one.
"""
uses_parameter(k, integrand::AbstractString) =
    occursin(Regex("\\b$k\\b"), rewrite_undefined(integrand, (f, order) -> "(" * order * ")"))

"""
    translate(s, dialect) -> String

Rewrite a Maple-like expression for `dialect` (:julia, :giac, :sympy, :maxima,
:fricas): function names and constants from the tables, `^` kept except for
:sympy (`**`). Throws on an unsupported function.
"""
function translate(s::AbstractString, dialect::Symbol)
    # each undefined function is a name of its own until the rest is translated
    calls = String[]
    s = rewrite_undefined(s, function (f, k)
        haskey(UNDEFINED, dialect) || error("unsupported function $f: undefined functions have no translation for this system")
        write, symbolic = UNDEFINED[dialect]
        symbolic || tryparse(Int, k) !== nothing ||
            error("unsupported function Derivative: this system has no derivative of a symbolic order ($k)")
        push!(calls, write(f, k))
        "undefined$(length(calls))_"
    end)
    dialect == :check && (dialect = :julia)
    out = translate_defined(s, dialect)
    isempty(calls) ? out : replace(out, r"undefined(\d+)_" => t -> calls[parse(Int, t[10:end-1])])
end
function translate_defined(s::AbstractString, dialect::Symbol)
    tbl, consts = TABLES[dialect], CONSTS[dialect]
    occursin(r"\b(Zeta|Ei|GAMMA)\s*\(", s) && (s = rewrite_arity(s, dialect))
    out = IOBuffer()
    i = firstindex(s); n = lastindex(s)
    while i <= n
        c = s[i]
        if isletter(c) || c == '_'
            j = i
            while j <= n && (isletter(s[j]) || isdigit(s[j]) || s[j] == '_'); j = nextind(s, j); end
            id = s[i:prevind(s, j)]
            # a function call?
            k = j
            while k <= n && isspace(s[k]); k = nextind(s, k); end
            iscall = k <= n && s[k] == '('
            if iscall
                id in UNSUPPORTED && error("unsupported function $id")
                id in get(NO_TRANSLATION, dialect, ()) && error("unsupported function $id: no translation for this system")
                print(out, get(tbl, id, id))
            else
                print(out, get(consts, id, id))
            end
            i = j
        elseif c == '^' && dialect == :sympy
            print(out, "**"); i = nextind(s, i)
        else
            print(out, c); i = nextind(s, i)
        end
    end
    String(take!(out))
end

"""
    leaf_count(s) -> Int

Number of leaves of a printed expression: numbers and identifiers, counting a
function name as a leaf (the leaf count of the 12000.org grading, roughly).
"""
leaf_count(s::AbstractString) = count(_ -> true, eachmatch(r"[A-Za-z_][A-Za-z_0-9]*|\d+(?:\.\d+)?", s))

"""
    julia_expr(s) -> Expr

The Maple-like expression parsed as a Julia expression (after `translate(s, :julia)`).
"""
julia_expr(s::AbstractString) = Meta.parse(translate(s, :julia))

# ---------------------------------------------------------------------------
# plain-Julia evaluation at a point (complex arithmetic, so that square roots
# and logarithms of negative values are defined)
# ---------------------------------------------------------------------------
module Fns
    # a zero imaginary part made +0.0 after every operation of an evaluated expression: Julia's complex arithmetic gives
    # -0.0 (cos(2.53 + 0.0im) is -0.819 - 0.0im, -(1.7 + 0.0im) is -1.7 - 0.0im), which puts a power or a root of a
    # negative real on the other side of its cut; +0.0 gives the principal value every system gives (test/integration_cuts.jl)
    _cz(z::Complex) = complex(real(z), imag(z) + 0.0)
    _cz(z) = z
    using SpecialFunctions: gamma, zeta, erf, erfc, erfi, expint
    # polylog, expinti, sinint, cosint, sinhint, coshint, FresnelC, FresnelS and lambertw at complex arguments
    include("special_functions.jl")
    # the k-th derivative at x of the function put in for f (stand_in)
    function stand_in_value(f, k, x, choice)
        isreal(k) && isinteger(real(k)) && real(k) >= 0 || error("order $k of a derivative")
        n = Int(real(k))
        c, (A, p), (B, q) = parentmodule(@__MODULE__).STAND_INS[Int(real(choice))][f]
        (n == 0 ? float(c) : 0.0) + A * float(p)^n * exp(p * x) + B * float(q)^n * sin(q * x + n * pi / 2)
    end
    # functions of no integrand of benches F and H (they occur in references only, which are not evaluated)
    EllipticF(z, m) = error("EllipticF: not evaluated")
    EllipticE(z, m) = error("EllipticE: not evaluated")
    EllipticPi(z, n, m) = error("EllipticPi: not evaluated")
    hypergeom(a, b, z) = error("hypergeom: not evaluated")
    Li(z) = error("Li: not evaluated")
    Psi(z) = error("Psi: not evaluated")
    lnGAMMA(z) = error("lnGAMMA: not evaluated")
    # residual integral of an OSR replacement, int(lambda t. H)(x): numeric quadrature from a fixed base point
    # (the comparison with a certified antiderivative is up to a constant, so the base point does not matter)
    const OSR_BASE = 0.31
    function osr_int(f, x)
        simpson(a, b, fa, fm, fb, whole, depth) = begin
            m = (a + b) / 2; lm = (a + m) / 2; rm = (m + b) / 2
            flm, frm = f(lm), f(rm)
            left = (m - a) / 6 * (fa + 4flm + fm); right = (b - m) / 6 * (fm + 4frm + fb)
            (depth <= 0 || abs(left + right - whole) <= 1e-10 * max(1.0, abs(left + right))) && return left + right + (left + right - whole) / 15
            simpson(a, m, fa, flm, fm, left, depth - 1) + simpson(m, b, fm, frm, fb, right, depth - 1)
        end
        a, b = ComplexF64(OSR_BASE), ComplexF64(x)
        a == b && return zero(ComplexF64)
        fa, fb, fm = f(a), f(b), f((a + b) / 2)
        simpson(a, b, fa, fm, fb, (b - a) / 6 * (fa + 4fm + fb), 40)
    end
end

"""
    make_evaluator(s, names) -> f

A function `f(point::Dict{Symbol,Float64}) -> ComplexF64` evaluating the
Maple-like expression `s` with every symbol of `names` bound to its complex
value at the point. Compiled once per expression (a closure over a generated
function); throws at evaluation if a function is not available.
"""
canonical_zeros(ex) = ex isa Expr && ex.head === :call ?
    Expr(:call, :_cz, Expr(:call, ex.args[1], map(canonical_zeros, ex.args[2:end])...)) : ex

function make_evaluator(s::AbstractString, names::Vector{Symbol})
    ex = canonical_zeros(Meta.parse(translate(s, :check)))
    args = Expr(:tuple, names...)
    fn = Core.eval(Fns, Expr(:->, args, ex))
    Base.invokelatest(() -> nothing)
    pt -> Base.invokelatest(fn, (ComplexF64(pt[nm]) for nm in names)...)
end

end # module
