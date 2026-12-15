# RSSN adapter: the Rust computer algebra system rssn through its Julia bindings (bindings/julia of
# https://github.com/Apich-Organization/rssn, release v0.3.1, Apache-2.0). Every request is a term of RSSN's own
# syntax, reduced by `compute`; an answer is RSSN's printed result, evaluated numerically for the checks by RSSN's
# `eval_term` (real and complex) or, when RSSN cannot evaluate, by the system-neutral evaluator of lib/mapleish.jl.
#
# The shared library is the release asset of v0.3.1, checked against its SHA-256 and kept in the depot.
import Downloads, SHA

const RSSN_RELEASE = "0.3.1"
const RSSN_TARBALL = "https://github.com/Apich-Organization/rssn/releases/download/v0.3.1/rssn-0.3.1-linux-x86_64-julia.tar.gz"
const RSSN_SHA256 = "c0f2d0d35a965b3cba98e4cdb5ab4692a760459da562cf2926ca34a10d0f7bd9"
function rssn_library()
    haskey(ENV, "RSSN_LIB") && return ENV["RSSN_LIB"]
    dir = joinpath(first(DEPOT_PATH), "casbench", "rssn-$RSSN_RELEASE")
    lib = joinpath(dir, "RSSN", "lib")
    if !isfile(joinpath(lib, "librssn.so"))
        mkpath(dir)
        tgz = joinpath(dir, "rssn.tar.gz")
        Downloads.download(RSSN_TARBALL, tgz)
        bytes2hex(open(SHA.sha256, tgz)) == RSSN_SHA256 || error("rssn library: checksum mismatch for $RSSN_TARBALL")
        run(`tar -xzf $tgz -C $dir`)
        rm(tgz)
    end
    ENV["RSSN_LIB"] = lib
end
rssn_library()
using RSSN

const SYSTEM = "RSSN"
const SESSION = Session()

isdefined(Main, :Mapleish) || include(joinpath(@__DIR__, "..", "mapleish.jl"))

# ---- expressions of the problem files (benches B and D build them with Julia operators on VAR) -------------------
# an RSSN expression as text; the operators and functions of the problem files build its text
struct RX
    s::String
end
Base.string(x::RX) = x.s
rx(x::RX) = "(" * x.s * ")"
rx(x::Integer) = x < 0 ? "($x)" : string(x)
rx(x::Rational) = "(" * string(numerator(x)) * "/" * string(denominator(x)) * ")"
rx(x::AbstractFloat) = isinf(x) ? (x > 0 ? "oo" : "(-oo)") : "(" * repr(Float64(x)) * ")"
rx(x::AbstractString) = "(" * x * ")"
const RXLike = Union{RX, Number}
for (op, sym) in ((:+, "+"), (:-, "-"), (:*, "*"), (:/, "/"), (:^, "^"), (://, "/"))
    @eval Base.$op(a::RX, b::RX) = RX(rx(a) * $sym * rx(b))
    @eval Base.$op(a::RX, b::Number) = RX(rx(a) * $sym * rx(b))
    @eval Base.$op(a::Number, b::RX) = RX(rx(a) * $sym * rx(b))
end
Base.:-(a::RX) = RX("-" * rx(a))
Base.:+(a::RX) = a
for (f, name) in ((:sin, "sin"), (:cos, "cos"), (:tan, "tan"), (:exp, "exp"), (:log, "ln"), (:sqrt, "sqrt"),
                  (:sinh, "sinh"), (:cosh, "cosh"), (:tanh, "tanh"), (:asin, "asin"), (:acos, "acos"), (:atan, "atan"),
                  (:abs, "abs"))
    @eval Base.$f(a::RX) = RX($name * rx(a))
end
const VAR = Dict{Symbol,Any}(s => RX(string(s)) for s in (:x, :y, :z, :u, :v, :w, :a, :b, :c, :s, :t, :k, :n, :d, :e, :f,
                                                           :g, :h, :m, :p, :q, :r, :j, :i, :A, :B, :C, :D, :F))
VAR[:pi] = RX("pi")

# ---- answers -------------------------------------------------------------------------------------------------------
struct RAnswer
    text::String
end
Base.string(a::RAnswer) = a.text
Base.show(io::IO, a::RAnswer) = print(io, a.text)
const INPUT_PREFIX = Ref("")
function request(src::AbstractString)
    log_input!(src)
    RAnswer(compute(parse_term(SESSION, src)).text)
end
call(op, args...) = request(op * "(" * join((a isa RX ? a.s : a isa AbstractString ? a : rx(a) for a in args), ", ") * ")")

# the top-level items of "list(a, b, ...)" (solve, eigenvals, groebner, diophantine)
function list_items(t::AbstractString)
    t = strip(t)
    (startswith(t, "list(") && endswith(t, ")")) || return [String(t)]
    split_top(t[6:end-1], ',')
end
function split_top(s::AbstractString, sep::Char)
    out = String[]; depth = 0; start = 1
    for (i, c) in pairs(s)
        c == '(' && (depth += 1); c == ')' && (depth -= 1)
        if c == sep && depth == 0
            push!(out, strip(s[start:prevind(s, i)])); start = nextind(s, i)
        end
    end
    push!(out, strip(s[start:end]))
    out
end
# the factors of a printed product "2*(x - 1)^2*(x + 1)": (unit, [(factor, multiplicity)]) as bench D checks them
function factor_list(t::AbstractString)
    unit = RAnswer("1"); fs = Tuple{RAnswer,Int}[]
    for p in split_top(strip(t), '*')
        m = match(r"^\((.*)\)\^(\d+)$", p)
        if m !== nothing && occursin(r"[A-Za-z]", m[1])
            push!(fs, (RAnswer(m[1]), parse(Int, m[2])))
        elseif occursin(r"[A-Za-z]", p)
            m2 = match(r"^(.*)\^(\d+)$", p)
            m2 === nothing ? push!(fs, (RAnswer(strip(p, ['(', ')'])), 1)) : push!(fs, (RAnswer(strip(m2[1], ['(', ')'])), parse(Int, m2[2])))
        else
            unit = RAnswer(unit.text == "1" ? p : unit.text * "*" * p)
        end
    end
    (unit, fs)
end

FACTOR(f) = factor_list(call("factor", f).text)
SOLVE(lhs, rhs, x) = [RAnswer(s) for s in list_items(call("solve", RX(rx(lhs) * "-" * rx(rhs)), x).text)]
function DIOPHANTINE(lhs, rhs, u, v, k)
    items = list_items(call("diophantine", RX(rx(lhs) * "-" * rx(rhs)), RX("list(" * u.s * ", " * v.s * ")")).text)
    length(items) == 2 || return nothing
    (RAnswer(items[1]), RAnswer(items[2]), "t")          # RSSN names the free integer parameter t
end
DET(M) = call("det", RX("list(" * join(("list(" * join((rx(e) for e in row), ", ") * ")" for row in M), ", ") * ")"))
EIGENVALS(M) = [RAnswer(s) for s in list_items(DET_LIKE("eigenvals", M).text)]
DET_LIKE(op, M) = call(op, RX("list(" * join(("list(" * join((rx(e) for e in row), ", ") * ")" for row in M), ", ") * ")"))
GROEBNER(F, vars) = [RAnswer(s) for s in list_items(call("groebner", RX("list(" * join((rx(f) for f in F), ", ") * ")"),
                                                          RX("list(" * join((v.s for v in vars), ", ") * ")")).text)]
SERIES(f, x, n) = call("taylor", f, x, 0, n)          # through x^n, as the other adapters (bench D checks order 6)
SIMPLIFY(f) = (log_input!("simplify(" * f.s * ")"); RAnswer(simplify(SESSION, f.s).text))
function DESOLVE_IVP(eq_lhs, eq_rhs, yname, t, y0)
    rhs = eq_rhs(RX(yname * "(" * t.s * ")"))
    out = call("dsolve", RX("diff(" * yname * "(" * t.s * "), " * t.s * ") = " * rhs.s),
               RX(yname * "(" * t.s * ")"), RX("list(" * yname * "(0) = " * string(y0) * ")"))
    s = strip(out.text)
    m = match(r"^[^=]+=\s*(.+)$", s)
    m === nothing ? out : RAnswer(strip(m[1]))
end
function GCD(p, q)
    m = match(r"\b([a-zA-Z])\b", p.s * " " * q.s)
    var = m === nothing ? RX("x") : RX(m[1])
    call("pgcd", p, q, var)
end
function ASSUME_SIMPLIFY(f, x)
    log_input!("assuming(" * x.s * " > 0) " * f.s)
    assuming() do ctx
        assume_comparison!(ctx, x.s, ">", 0)
        cfg = with_context!(Config(), ctx)
        RAnswer(compute(parse_term(SESSION, f.s), cfg).text)
    end
end

# ---- text operations (benches F, H, I: Maple-like text) -------------------------------------------------------------
tr(s) = Mapleish.translate(s, :rssn)
INTEGRATE_TEXT(integrand::String, var::String, params = nothing) = call("integral", RX(tr(integrand)), RX(var))
EXPAND_TEXT(s) = call("expand", RX(tr(s)))
EXPAND_DIFF_TEXT(s, v) = call("diff", RX("expand(" * tr(s) * ")"), RX(v))
SERIES_TEXT(s, v, x0, nn) = call("taylor", RX(tr(s)), RX(v), x0, nn)
function SUBS_TEXT(s, rules)
    src = tr(s); log_input!("substitute(" * src * ")")
    t = parse_term(SESSION, src)
    froms = UInt32[parse_term(SESSION, tr(string(l))).handle for (l, _) in rules]
    tos = UInt32[parse_term(SESSION, tr(string(r))).handle for (_, r) in rules]
    h = GC.@preserve froms tos begin
        ccall(RSSN._sym(:rssn_term_substitute), UInt32,
              (Ptr{Cvoid}, UInt32, Ptr{UInt32}, Ptr{UInt32}, Csize_t),
              SESSION.ptr, t.handle, pointer(froms), pointer(tos), length(froms))
    end
    h == 0 && error(last_error())
    RAnswer(RSSN.text(Term(SESSION, h)))
end
function EVAL_TEXT(s, pt)
    t = parse_term(SESSION, tr(s)); log_input!(tr(s))
    eval_term(t, Dict(string(k) => Float64(v) for (k, v) in pt))
end
struct CodegenAnswer
    values::Vector{Float64}
    elapsed::Float64
    text::String
end
Base.string(c::CodegenAnswer) = c.text
function CODEGEN_TEXT(s, vars, points)
    src = tr(s); log_input!("compile_term(" * src * ")")
    ct = compile_term(parse_term(SESSION, src), String[string(v) for v in vars])
    n = length(points)
    cols = [Float64[Float64(p[j]) for p in points] for j in eachindex(vars)]
    vals = Vector{Float64}(undef, n)
    t0 = time_ns()
    eval_batch!(vals, ct, cols)
    CodegenAnswer(vals, (time_ns() - t0) / 1e9, "compile_term: $n calls")
end

const OPS = Dict{Symbol,Any}(
    :expand => f -> call("expand", f), :factor => FACTOR, :integrate => (f, x) -> call("integral", f, x),
    :simplify => SIMPLIFY, :solve => SOLVE, :diophantine => DIOPHANTINE,
    :laplace => (f, t, s) -> call("laplace", f, t, s), :ilaplace => (F, s, t) -> call("inverse_laplace", F, s, t),
    :ztrans => (f, n, z) -> call("ztransform", f, n, z), :partfrac => (f, x) -> call("apart", f, x),
    :limit => (f, x, a) -> call("limit", f, x, a), :series => SERIES, :sum => (f, k, a, b) -> call("sum", f, k, a, b),
    :gcd => GCD, :resultant => (p, q, x) -> call("resultant", p, q, x),
    :discriminant => (p, x) -> call("discriminant", p, x), :groebner => GROEBNER, :det => DET, :eigenvals => EIGENVALS,
    :ifactor => n -> [parse(BigInt, l[1]) => parse(Int, l[2]) for l in (list_items(i) for i in list_items(call("factorint", n).text))],
    :trigsimp => f -> call("trigsimp", f),
    :desolve_ivp => DESOLVE_IVP, :assume_simplify => ASSUME_SIMPLIFY, :cfactor => f -> call("cfactor", f),
    :integrate_text => INTEGRATE_TEXT,
    :expand_text => EXPAND_TEXT, :expand_diff_text => EXPAND_DIFF_TEXT, :series_text => SERIES_TEXT,
    :eval_text => EVAL_TEXT, :subs_text => SUBS_TEXT, :codegen_text => CODEGEN_TEXT,
)

# the numeric value of an answer: at real or complex points, RSSN's own evaluation of its term (eval_term);
# when RSSN cannot evaluate, its printed text read as Maple-like text and evaluated in plain Julia
const TERMS = Dict{String,Any}()
const EVALUATORS = Dict{Tuple{String,Vector{Symbol}},Any}()
function rssn_value(text, vals)
    t = get!(TERMS, text) do
        try parse_term(SESSION, text) catch; nothing end
    end
    t === nothing && return nothing
    v = try
        if all(x -> x isa Real, values(vals))
            eval_term(t, Dict(string(k) => Float64(x) for (k, x) in vals))
        else
            eval_term(t, Dict(string(k) => ComplexF64(x) for (k, x) in vals))
        end
    catch
        nothing
    end
    v isa Number && isfinite(abs(v)) ? v : nothing
end
function EVAL(ex, vals)
    ex isa Number && return ex
    (ex isa RAnswer || ex isa RX) || return nothing
    v = rssn_value(string(ex), vals)
    v === nothing || return v
    names = sort!(collect(keys(vals)); by = string)
    # RSSN prints Euler's number as E (Maple-like text has no such constant; no benchmark parameter is named E)
    text = replace(string(ex), r"(?<![A-Za-z_])E(?![A-Za-z_0-9(])" => "exp(1)")
    # and its special functions in lower case (si, ci, ei, shi, chi): the Maple-like names the evaluator knows
    text = replace(text, r"(?<![A-Za-z_])(si|ci|ei|shi|chi)\(" => m -> uppercasefirst(m[1:end-1]) * "(")
    f = get!(EVALUATORS, (text, names)) do
        try Mapleish.make_evaluator(text, names) catch; nothing end
    end
    f === nothing && return nothing
    try
        v = f(vals); isfinite(abs(v)) ? v : nothing
    catch
        nothing
    end
end
NTERMS(ex) = length(split_top(replace(string(ex), r"(?<=[^(^*/])\s*-\s*" => " + -"), '+'))
NFACTORS(ex) = length(split_top(string(ex), '*'))
IS_EXACT(ex) = !occursin(r"\d\.\d", string(ex))
# an integral, a limit or a sum left unevaluated, or an operation RSSN returns as it was asked
UNSOLVED(op, out) = (out isa RAnswer || out isa AbstractString) &&
                    occursin(r"(?<![A-Za-z_])(integral|limit|sum|gcd|laplace|inverse_laplace|ztransform)\(", string(out))
CLEARCACHE() = nothing
VERSIONS() = ["RSSN" => string(pkgversion(RSSN)), "librssn" => "$RSSN_RELEASE ($(basename(RSSN_TARBALL)), sha256 $RSSN_SHA256)"]
