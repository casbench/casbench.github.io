# mathilda adapter: the Mathematica-like computer algebra kernel in C99 by S. Blake (https://github.com/stblake/mathilda,
# Apache-2.0), suggested in issue 16. The binary is the self-contained Linux build of a release, pinned in flake.nix.
#
# One process per call (`Mathilda -file script.m`), as for Maxima: the script computes the answer, prints it in
# InputForm between markers with its in-process time, then the answer's values at the points the check uses, computed
# by mathilda itself (N[answer /. {x -> ..., a -> ...}]), at both sets of parameter values of benches F and H and at
# the complex point. Problems built from Julia operators on VAR (benches B and D) are printed as Mathematica text
# (struct MX); an answer of B or D is evaluated by a further mathilda call when a check asks for its value.
#
# Symbols: x, y, ... and the lower-case parameters keep their names; the upper-case ones (A, B, C, D, F) are renamed
# pA, pB, pC, pD, pF, since C, D, E, I and N are built-in symbols of the Mathematica language.

const MATHILDA = get(ENV, "MATHILDA", "Mathilda")
const CASE_LIMIT = get(ENV, "BENCH_CASE_TIMEOUT", "600")   # seconds; a subprocess never outlives the case
const SYSTEM = "mathilda"
const REPEATS = 1                      # one process per case; the warm time is the in-process time

isdefined(Main, :Mapleish) || include(joinpath(@__DIR__, "..", "mapleish.jl"))

# ---- names ------------------------------------------------------------------------------------------------------------
msym(s) = (t = string(s); t == "pi" ? "Pi" : t == "im" ? "I" : t == "Inf" ? "Infinity" :
                         (length(t) == 1 && isuppercase(t[1])) ? "p" * t : t)

# functions of the Julia translation of the Maple-like text (lib/mapleish.jl) and their Mathematica names; a function
# whose convention differs is rewritten below (elliptic integrals); one absent from both is not translated (an error)
const FUNCS = Dict(:sin => "Sin", :cos => "Cos", :tan => "Tan", :cot => "Cot", :sec => "Sec", :csc => "Csc",
                   :sinh => "Sinh", :cosh => "Cosh", :tanh => "Tanh", :coth => "Coth", :sech => "Sech", :csch => "Csch",
                   :asin => "ArcSin", :acos => "ArcCos", :atan => "ArcTan", :acot => "ArcCot", :asec => "ArcSec",
                   :acsc => "ArcCsc", :asinh => "ArcSinh", :acosh => "ArcCosh", :atanh => "ArcTanh", :acoth => "ArcCoth",
                   :asech => "ArcSech", :acsch => "ArcCsch", :exp => "Exp", :log => "Log", :sqrt => "Sqrt", :abs => "Abs",
                   :sign => "Sign", :gamma => "Gamma", :zeta => "Zeta", :erf => "Erf", :erfc => "Erfc", :erfi => "Erfi",
                   :expinti => "ExpIntegralEi", :expint => "ExpIntegralE", :sinint => "SinIntegral",
                   :cosint => "CosIntegral", :sinhint => "SinhIntegral", :coshint => "CoshIntegral",
                   :lambertw => "ProductLog", :polylog => "PolyLog", :FresnelC => "FresnelC", :FresnelS => "FresnelS",
                   :Li => "LogIntegral", :lnGAMMA => "LogGamma", :Psi => "PolyGamma", :floor => "Floor",
                   :ceil => "Ceiling", :Heaviside => "HeavisideTheta", :Dirac => "DiracDelta")

mnum(x::Integer) = x < 0 ? "($x)" : string(x)
mnum(x::AbstractFloat) = (isinf(x) ? (x > 0 ? "Infinity" : "(-Infinity)") :
                          "(" * replace(repr(Float64(x)), r"e([+-]?\d+)$" => s"*^\1") * ")")
mnum(x::Rational) = "(" * string(numerator(x)) * "/" * string(denominator(x)) * ")"
mnum(z::Complex) = "(" * mnum(real(z)) * "+" * mnum(imag(z)) * "*I)"

# a Julia expression of the translated Maple-like text, printed in Mathematica; every operand in parentheses
function mexpr(ex)
    ex isa Number && return mnum(ex)
    ex isa Symbol && return msym(ex)
    ex isa Expr || error("mathilda: cannot translate $(repr(ex))")
    if ex.head === :call
        f, args = ex.args[1], ex.args[2:end]
        if f in (:+, :*) ; return "(" * join(map(mexpr, args), f === :+ ? " + " : "*") * ")"
        elseif f === :- ; return length(args) == 1 ? "(-" * mexpr(args[1]) * ")" : "(" * mexpr(args[1]) * " - " * mexpr(args[2]) * ")"
        elseif f in (:/, ://) ; return "(" * mexpr(args[1]) * "/" * mexpr(args[2]) * ")"
        elseif f === :^ ; return "(" * mexpr(args[1]) * ")^(" * mexpr(args[2]) * ")"
        # Maple's EllipticF(z, k), EllipticE(z, k), EllipticPi(z, nu, k) take the sine of the amplitude and the modulus;
        # Mathematica's the amplitude and the parameter m = k^2 (and EllipticPi's characteristic first)
        elseif f === :EllipticF ; return "EllipticF[ArcSin[$(mexpr(args[1]))], ($(mexpr(args[2])))^2]"
        elseif f === :EllipticE
            return length(args) == 1 ? "EllipticE[($(mexpr(args[1])))^2]" : "EllipticE[ArcSin[$(mexpr(args[1]))], ($(mexpr(args[2])))^2]"
        elseif f === :EllipticPi ; return "EllipticPi[$(mexpr(args[2])), ArcSin[$(mexpr(args[1]))], ($(mexpr(args[3])))^2]"
        elseif f === :hypergeom ; return "HypergeometricPFQ[" * join(map(mexpr, args), ", ") * "]"
        elseif f === :zeta && length(args) == 2 ; return "HurwitzZeta[" * join(map(mexpr, args), ", ") * "]"
        elseif haskey(FUNCS, f) ; return FUNCS[f] * "[" * join(map(mexpr, args), ", ") * "]"
        else error("unsupported function $f: no translation for mathilda")
        end
    elseif ex.head === :vect
        return "{" * join(map(mexpr, ex.args), ", ") * "}"
    end
    error("mathilda: cannot translate $(repr(ex))")
end
mtext(s::AbstractString) = mexpr(Mapleish.julia_expr(s))

# ---- expressions of the problem files (benches B and D build them with Julia operators on VAR) --------------------
struct MX
    s::String
end
Base.string(x::MX) = x.s
mx(x::MX) = "(" * x.s * ")"
mx(x::Number) = mnum(x)
mx(x::AbstractString) = "(" * x * ")"
for (op, sym) in ((:+, "+"), (:-, "-"), (:*, "*"), (:/, "/"), (:^, "^"), (://, "/"))
    @eval Base.$op(a::MX, b::MX) = MX(mx(a) * $sym * mx(b))
    @eval Base.$op(a::MX, b::Number) = MX(mx(a) * $sym * mx(b))
    @eval Base.$op(a::Number, b::MX) = MX(mx(a) * $sym * mx(b))
end
Base.:-(a::MX) = MX("-" * mx(a))
Base.:+(a::MX) = a
for f in (:sin, :cos, :tan, :exp, :log, :sqrt, :sinh, :cosh, :tanh, :asin, :acos, :atan, :abs)
    @eval Base.$f(a::MX) = MX($(FUNCS[f]) * "[" * a.s * "]")
end
const VAR = Dict{Symbol,Any}(s => MX(msym(s)) for s in (:x, :y, :z, :u, :v, :w, :a, :b, :c, :s, :t, :k, :n, :d, :e, :f,
                                                         :g, :h, :m, :p, :q, :r, :j, :i, :A, :B, :C, :D, :F))
VAR[:pi] = MX("Pi")

# ---- running mathilda ---------------------------------------------------------------------------------------------------
struct MAnswer
    text::String                       # the answer in InputForm
    values::AbstractDict               # point_key(x, params) => value at the check points (F, H), or x => value (I)
    elapsed::Float64                   # seconds of the operation inside mathilda
    answer_ns::UInt64
end
MAnswer(text) = MAnswer(text, Dict{Any,ComplexF64}(), NaN, UInt64(0))
Base.string(a::MAnswer) = a.text
Base.show(io::IO, a::MAnswer) = print(io, a.text)

function run_mathilda(lines::Vector{String})
    path = tempname() * ".m"
    write(path, join(lines, "\n") * "\n")
    log_input!(join(lines, "\n"))
    out = String[]; answer_ns = UInt64(0)
    try
        io = open(pipeline(`timeout -k 5 $CASE_LIMIT $MATHILDA -file $path`; stderr = devnull), "r")
        try
            for line in eachline(io)
                push!(out, line)
                if answer_ns == 0 && startswith(line, "<<ANS>>")
                    answer_ns = time_ns()
                    notify_answer(strip(line[8:end]), answer_ns)
                end
            end
        finally
            close(io)
        end
    finally
        rm(path; force = true)
    end
    txt = join(out, "\n")
    get(ENV, "BENCH_DEBUG", "0") == "1" && (println(stderr, "--- mathilda output\n", txt); flush(stderr))
    txt, answer_ns
end
marker(txt, m) = (r = match(Regex("(?m)^" * m * "(.*)\$"), txt); r === nothing ? nothing : strip(r[1]))

# "0.4054651081081644 + 3.141592653589793*I", "-1.5*I", "1.2*^-7", "Indeterminate"
function parse_number(s::AbstractString)
    t = replace(replace(s, " " => ""), "*^" => "e")
    num = r"[+-]?(?:\d+\.?\d*|\.\d+)(?:e[+-]?\d+)?"
    occursin(Regex("^" * num.pattern * "\$"), t) && return ComplexF64(parse(Float64, t))
    m = match(Regex("^(" * num.pattern * ")?([+-](?:\\d+\\.?\\d*|\\.\\d+)?(?:e[+-]?\\d+)?)\\*?I\$"), t)
    if m !== nothing
        im_ = m[2] in ("+", "-") ? m[2] * "1" : m[2]
        return ComplexF64(m[1] === nothing ? 0.0 : parse(Float64, m[1]), parse(Float64, im_))
    end
    t == "I" && return ComplexF64(0, 1)
    t == "-I" && return ComplexF64(0, -1)
    nothing
end

rules(vals) = "{" * join([msym(k) * " -> " * mnum(v) for (k, v) in vals], ", ") * "}"
# a request: the operation, its answer and its in-process time, then the values asked for
function request(op::String; points = Any[])
    lines = ["t0 = AbsoluteTime[];", "res = " * op * ";", "t1 = AbsoluteTime[];",
             "Print[\"<<ANS>>\", ToString[res, InputForm]];", "Print[\"<<TIME>>\", ToString[N[t1 - t0], InputForm]];"]
    for (i, (key, vals)) in enumerate(points)
        push!(lines, "Print[\"<<V$i>>\", ToString[N[res /. $(rules(vals))], InputForm]];")
    end
    txt, answer_ns = run_mathilda(lines)
    ans = marker(txt, "<<ANS>>")
    ans === nothing && error("mathilda gave no answer: " * first(strip(replace(txt, "\n" => " ")), 300))
    t = marker(txt, "<<TIME>>")
    values = Dict{Any,ComplexF64}()
    for (i, (key, _)) in enumerate(points)
        v = marker(txt, "<<V$i>>")
        v === nothing && continue
        c = parse_number(v)
        c === nothing || (values[key] = c)
    end
    MAnswer(ans, values, t === nothing ? NaN : something(tryparse(Float64, replace(t, "*^" => "e")), NaN), answer_ns)
end

# ---- benches F and H: integration of the Maple-like text ----------------------------------------------------------------
check_points(integrand, params) =
    integration_points(params, Main.check_xs(integrand, params), Main.complex_sample_enabled(integrand, params), Main.FCOMPLEX_POINT)
function INTEGRATE_TEXT(integrand::String, var::String, params = Main.FPARAMS)
    f = mtext(integrand)
    used(p) = [(k, v) for (k, v) in p if occursin(Regex("\\b$k\\b"), integrand)]
    pts = [(point_key(xv, p), [(Symbol(var), xv); used(p)]) for (xv, p) in check_points(integrand, params)]
    request("Integrate[$f, $(msym(var))]"; points = pts)
end

# ---- bench I: text operations -------------------------------------------------------------------------------------------
EXPAND_TEXT(s) = request("Expand[$(mtext(s))]")
EXPAND_DIFF_TEXT(s, v) = request("D[Expand[$(mtext(s))], $(msym(v))]")
SERIES_TEXT(s, v, x0, nn) = request("Normal[Series[$(mtext(s)), {$(msym(v)), $(mnum(x0)), $nn}]]")
SUBS_TEXT(s, rs) = request("ReplaceAll[$(mtext(s)), {" * join([msym(l) * " -> " * mtext(r) for (l, r) in rs], ", ") * "}]")
function EVAL_TEXT(s, pt)
    a = request("N[ReplaceAll[$(mtext(s)), $(rules([(Symbol(k), v) for (k, v) in pt]))]]")
    c = parse_number(a.text)
    c === nothing ? nothing : (abs(imag(c)) < 1e-12 ? real(c) : c)
end

# ---- benches B and D --------------------------------------------------------------------------------------------------
call(op, args...) = request(op * "[" * join((a isa MX ? a.s : a isa AbstractString ? a : mx(a) for a in args), ", ") * "]")
# the top-level items of "{a, b, ...}"
function list_items(t::AbstractString)
    t = strip(t)
    (startswith(t, "{") && endswith(t, "}")) || return [String(t)]
    out = String[]; depth = 0; start = 2
    for (i, c) in pairs(t)
        i == 1 && continue
        c in ('(', '[', '{') && (depth += 1); c in (')', ']', '}') && (depth -= 1)
        if (c == ',' && depth == 0) || i == lastindex(t)
            push!(out, strip(t[start:prevind(t, i)])); start = nextind(t, i)
        end
    end
    filter(!isempty, out)
end
# FactorList: {{unit, 1}, {f1, m1}, ...}
function FACTOR(f)
    items = [list_items(it) for it in list_items(call("FactorList", f).text)]
    unit = MAnswer(items[1][1]); fs = [(MAnswer(p[1]), parse(Int, p[2])) for p in items[2:end]]
    (unit, fs)
end
# {{x -> a}, {x -> b}}: the values
rhs(item) = (m = match(r"->\s*(.*)$", item); m === nothing ? item : m[1])
SOLVE(lhs, r, x) = [MAnswer(rhs(only(list_items(s)))) for s in list_items(call("Solve", MX(mx(lhs) * " == " * mx(r)), x).text)]
function DIOPHANTINE(lhs, r, u, v, k)
    sols = list_items(call("Solve", MX(mx(lhs) * " == " * mx(r)), MX("{" * u.s * ", " * v.s * "}"), MX("Integers")).text)
    isempty(sols) && return nothing
    items = list_items(first(sols))
    length(items) == 2 || return nothing
    ue, ve = MAnswer(rhs(items[1])), MAnswer(rhs(items[2]))
    param = something(match(r"C\[\d+\]", ue.text * ve.text), (match = "C[1]",)).match
    (ue, ve, param)
end
matrix(M) = MX("{" * join(("{" * join((mx(e) for e in row), ", ") * "}" for row in M), ", ") * "}")
function DESOLVE_IVP(lhs, rhsf, y, t, y0)
    yt = MX(y * "[" * t.s * "]")
    ode = MX(y * "'[" * t.s * "] == " * mx(rhsf(yt)))
    sol = call("DSolve", MX("{" * ode.s * ", " * y * "[0] == " * mx(y0) * "}"), yt, t)
    MAnswer(rhs(only(list_items(only(list_items(sol.text))))))
end

const OPS = Dict{Symbol,Any}(
    :integrate_text => INTEGRATE_TEXT,
    :expand_text => EXPAND_TEXT, :expand_diff_text => EXPAND_DIFF_TEXT, :series_text => SERIES_TEXT,
    :subs_text => SUBS_TEXT, :eval_text => EVAL_TEXT, :codegen_text => missing,
    :expand => f -> call("Expand", f), :factor => FACTOR, :integrate => (f, x) -> call("Integrate", f, x),
    :simplify => f -> call("Simplify", f), :solve => SOLVE, :diophantine => DIOPHANTINE,
    :desolve_ivp => DESOLVE_IVP,
    :laplace => (f, t, s) -> call("LaplaceTransform", f, t, s), :ilaplace => (F, s, t) -> call("InverseLaplaceTransform", F, s, t),
    :ztrans => (f, n, z) -> call("ZTransform", f, n, z), :partfrac => (f, x) -> call("Apart", f, x),
    :limit => (f, x, a) -> call("Limit", f, MX(x.s * " -> " * mx(a))),
    :series => (f, x, n) -> request("Normal[Series[$(f.s), {$(x.s), 0, $n}]]"),
    :sum => (f, k, lo, hi) -> call("Sum", f, MX("{" * k.s * ", " * mx(lo) * ", " * mx(hi) * "}")),
    :gcd => (p, q) -> call("PolynomialGCD", p, q), :resultant => (p, q, x) -> call("Resultant", p, q, x),
    :discriminant => (p, x) -> call("Discriminant", p, x),
    :groebner => (F, vars) -> [MAnswer(s) for s in list_items(call("GroebnerBasis", MX("{" * join((mx(f) for f in F), ", ") * "}"),
                                                                    MX("{" * join((v.s for v in vars), ", ") * "}")).text)],
    :det => M -> call("Det", matrix(M)), :eigenvals => M -> [MAnswer(s) for s in list_items(call("Eigenvalues", matrix(M)).text)],
    :ifactor => n -> [parse(BigInt, p[1]) => parse(Int, p[2]) for p in (list_items(i) for i in list_items(call("FactorInteger", n).text))],
    :assume_simplify => (f, x) -> call("Simplify", f, MX(x.s * " > 0")),
    :trigsimp => f -> call("Simplify", f),
    :cfactor => f -> call("Factor", f, MX("GaussianIntegers -> True")),
)

# ---- values -----------------------------------------------------------------------------------------------------------
# precomputed at the check points of F and H (by point and parameters); else asked to mathilda (B, D, I)
const EVALS = Dict{Tuple{String,Vector{Pair{Symbol,ComplexF64}}},Any}()
function EVAL(ex, vals)
    ex isa Number && return ex
    (ex isa MAnswer || ex isa MX) || return nothing
    if ex isa MAnswer && !isempty(ex.values)
        return point_value(ex.values, vals)
    end
    key = (string(ex), sort!([k => ComplexF64(v) for (k, v) in vals]; by = p -> string(p[1])))
    get!(EVALS, key) do
        a = try request("N[ReplaceAll[$(string(ex)), $(rules(collect(vals)))]]") catch; nothing end
        a === nothing ? nothing : (c = parse_number(a.text); c === nothing ? nothing : (abs(imag(c)) < 1e-14 ? real(c) : c))
    end
end
# top-level terms and factors of the InputForm text
function split_top(s::AbstractString, seps)
    out = String[]; depth = 0; start = firstindex(s)
    for (i, c) in pairs(s)
        c in ('(', '[', '{') && (depth += 1); c in (')', ']', '}') && (depth -= 1)
        if depth == 0 && c in seps && i > firstindex(s) && s[prevind(s, i)] == ' '
            push!(out, strip(s[start:prevind(s, i)])); start = nextind(s, i)
        end
    end
    push!(out, strip(s[start:end]))
    filter(!isempty, out)
end
NTERMS(ex) = length(split_top(string(ex), ('+', '-')))
NFACTORS(ex) = (s = string(ex); depth = 0; n = 1; for c in s; c in "([{" && (depth += 1); c in ")]}" && (depth -= 1); (c == '*' && depth == 0) && (n += 1); end; n)
IS_EXACT(ex) = !occursin(r"\d\.\d", string(ex))
# an integral, a sum, a limit, a transform or a solution left unevaluated
UNSOLVED(op, out) = (out isa MAnswer || out isa AbstractString) &&
    occursin(r"(?<![A-Za-z])(Integrate|Sum|Limit|LaplaceTransform|InverseLaplaceTransform|ZTransform|DSolve|Solve)\[", string(out))
CLEARCACHE() = nothing
function VERSIONS()
    v = try strip(read(pipeline(`$MATHILDA -file $(let p = tempname() * ".m"; write(p, "Print[\$Version];\n"); p end)`; stderr = devnull), String)) catch; "unknown" end
    ["mathilda" => first(split(v, '\n'))]
end
