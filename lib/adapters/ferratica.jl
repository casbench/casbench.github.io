# Ferratica adapter: the computer algebra system in Go by C. Townhill built around the Risch algorithm
# (https://github.com/townhill/Ferratica, PolyForm-Noncommercial-1.0.0), for benches B, D, F, G, H and I. The binary is
# the Linux build of a release, pinned in flake.nix.
#
# One process per call, as for Maxima and mathilda. `ferratica integrate -- EXPR VAR --output json` prints one
# JSON object: a status (`antiderivative`, `non_elementary`, `undecided` or `error`), the answer as the program prints
# it, its own note about the verification of the answer, and the time of the integration. `non_elementary` is a proof
# that no elementary antiderivative exists, `undecided` is neither an answer nor a proof. Both are unsolved here; the
# line `∫ EXPR dVAR = verdict` is kept whole as the result, so that a proof stays visible next to the input.
#
# The values of an answer are the program's own: a second process, `ferratica evalf ANSWER --variable VAR
# --eval-points FILE`, evaluates the printed answer at the points of the check (lib/common.jl, integration_points),
# sums over the roots of a polynomial included, in 256-bit complex arithmetic. It runs after the answer is stamped, so
# that the time of an integration does not include the evaluation, and an answer stays recorded if the evaluation is
# cut short.
#
# The algebra operations of benches B, D and I are further subcommands (`expand`, `factor`, `simplify`, `solve`, ...),
# each printing one JSON object with a status (`ok`, `unsupported` when the program declines the problem, `error`),
# the result and the time of the operation. A problem built from Julia operators on VAR is printed in the program's
# syntax (struct BX). The value of such an answer is asked to `evalf` when a check wants it. The program has no
# code generation to machine code: `ferratica compile` compiles an expression once to bytecode run on a stack
# of float64 values and evaluates it at a list of points, and reports the time of the compilation and that of the
# calls separately. It is the compiled function of bench I.
#
# An expression is one argument of the command line, and the operating system limits an argument to 131072 bytes: a
# longer one (the tree of 100000 leaves of bench I, the expansion of 6545 terms) is written to a file and passed as
# `@path`, which the program reads in place of the argument.
#
# Symbols: the program reads `e`, `i` and `pi` as constants, and the benches have parameters named `e` and `i`. They
# are sent as `par_e` and `par_i`, in the integrand and in the points; Maple's `I` and `Pi` are sent as `i` and `pi`.
# The answer is recorded as the program prints it.

const FERRATICA = get(ENV, "FERRATICA", "ferratica")
const CASE_LIMIT = get(ENV, "BENCH_CASE_TIMEOUT", "600")   # seconds; a subprocess never outlives the case
const SYSTEM = "Ferratica"
const REPEATS = 1                      # one process per case
# Every system runs on one thread (docs/methodology.md). The program is written in Go, and over Q its groebner runs
# several primes and Buchberger's algorithm at once (about 5.5 cores on katsura8 over Q, v0.1.2): GOMAXPROCS=1 keeps
# it to one, as Giac is kept to one with threads:=1.
ferratica_cmd(args::Vector{String}) = addenv(`timeout -k 5 $CASE_LIMIT $FERRATICA $args`, "GOMAXPROCS" => "1")

# ---- the Maple-like text in the program's syntax ---------------------------------------------------------------------
const IDENT = r"[A-Za-z_][A-Za-z_0-9]*"
# Maple names the program does not read under that name; every other function keeps its name (arctan, ln, ...)
const TO_FER_FUNCS = Dict("LambertW" => "lambert_w")
const TO_FER_SYMS = Dict("I" => "i", "Pi" => "pi", "e" => "par_e", "i" => "par_i", "pi" => "par_pi")
# an identifier followed by an opening parenthesis is a function call
is_call(s, m) = (k = m.offset + ncodeunits(m.match); k <= ncodeunits(s) && s[k] == '(')
function rename(s::AbstractString, syms, funcs)
    out = IOBuffer(); last = 1
    for m in eachmatch(IDENT, s)
        # the exponent of a number (1.5e-3) is not an identifier
        m.offset > 1 && (isdigit(s[prevind(s, m.offset)]) || s[prevind(s, m.offset)] == '.') && continue
        print(out, SubString(s, last, prevind(s, m.offset)))
        print(out, is_call(s, m) ? get(funcs, m.match, m.match) : get(syms, m.match, m.match))
        last = m.offset + ncodeunits(m.match)
    end
    print(out, SubString(s, last))
    String(take!(out))
end
fer_text(s::AbstractString) = rename(s, TO_FER_SYMS, TO_FER_FUNCS)

# ---- the JSON the program prints ---------------------------------------------------------------------------------------
# objects as Dict{String,Any}, lists as Vector{Any}, numbers as Float64 (the environment has no JSON package)
function json_space(s, i)
    while i <= ncodeunits(s) && s[i] in (' ', '\n', '\t', '\r')
        i += 1
    end
    i
end
function json_string(s, i)             # s[i] is the opening quote
    out = IOBuffer(); i += 1
    while true
        c = s[i]
        if c == '"'
            return String(take!(out)), i + 1
        elseif c == '\\'
            e = s[i+1]
            if e == 'u'
                u = parse(UInt32, s[i+2:i+5]; base = 16); i += 6
                if 0xd800 <= u <= 0xdbff && s[i] == '\\' && s[i+1] == 'u'      # a surrogate pair
                    lo = parse(UInt32, s[i+2:i+5]; base = 16); i += 6
                    u = 0x10000 + ((u - 0xd800) << 10) + (lo - 0xdc00)
                end
                print(out, Char(u))
            else
                print(out, e == 'n' ? '\n' : e == 't' ? '\t' : e == 'r' ? '\r' : e == 'b' ? '\b' : e == 'f' ? '\f' : e)
                i += 2
            end
        else
            print(out, c); i = nextind(s, i)
        end
    end
end
function json_value(s, i)
    i = json_space(s, i)
    c = s[i]
    if c == '"'
        return json_string(s, i)
    elseif c == '{' || c == '['
        object = c == '{'
        stop = object ? '}' : ']'
        d = Dict{String,Any}(); l = Any[]
        i = json_space(s, i + 1)
        s[i] == stop && return (object ? d : l), i + 1
        while true
            if object
                s[i] == '"' || error("JSON: a name expected")
                k, i = json_string(s, i)
                i = json_space(s, i)
                s[i] == ':' || error("JSON: a colon expected")
                v, i = json_value(s, i + 1)
                d[k] = v
            else
                v, i = json_value(s, i)
                push!(l, v)
            end
            i = json_space(s, i)
            s[i] == stop && return (object ? d : l), i + 1
            s[i] == ',' || error("JSON: a comma expected")
            i = json_space(s, i + 1)
        end
    end
    m = match(r"true|false|null|-?[0-9][0-9.eE+-]*", s, i)
    (m === nothing || m.offset != i) && error("JSON: a value expected")
    t = m.match
    (t == "true" ? true : t == "false" ? false : t == "null" ? nothing : parse(Float64, t)), i + ncodeunits(t)
end
function json(s::AbstractString)
    v, i = json_value(s, firstindex(s))
    json_space(s, i) > ncodeunits(s) || error("JSON: text after the value")
    v
end

# ---- running the program -----------------------------------------------------------------------------------------------
struct FerAnswer
    text::String                       # the antiderivative, or the whole line of a verdict
    solved::Bool
    note::String                       # the program's own note on its verification of the answer
    elapsed::Float64                   # seconds of the integration inside the program
    answer_ns::UInt64                  # when the answer was read, before its values were asked
    # the program's values of the answer at the check points (F, H); nothing when a value is asked on demand (B, D, I)
    values::Union{Nothing,Dict{Any,ComplexF64}}
    free::Vector{String}               # the integer parameters of a general solution (solve)
end
FerAnswer(text, solved, note, elapsed, answer_ns, values) = FerAnswer(text, solved, note, elapsed, answer_ns, values, String[])
FerAnswer(text) = FerAnswer(text, true, "", NaN, time_ns(), Dict{Any,ComplexF64}())
# an answer of an algebra operation
algebra_answer(text, elapsed = NaN, answer_ns = time_ns(); free = String[]) =
    FerAnswer(String(text), true, "", elapsed, answer_ns, nothing, free)
Base.string(a::FerAnswer) = a.text
Base.show(io::IO, a::FerAnswer) = print(io, a.text)

# the antiderivative has no unevaluated part: no verdict, and no formal antiderivative of an unknown function
const VERDICTS = r"Non-elementary integral|Undecided:"
solved_text(s::AbstractString) = !occursin(VERDICTS, s) && !occursin("Derivative(-1)", s) && !occursin("∫", s)

# What the program wrote on standard output, and the first line it wrote on standard error. Each argument is one
# argument of the command: no shell reads it. A non-zero exit status is read from the output.
const ARG_LIMIT = 100_000             # bytes; one argument may have 131071 (MAX_ARG_STRLEN of Linux)
function run_ferratica(args::Vector{String})
    # an argument too long for a command line goes to a file, read by the program as `@path`
    files = String[]
    args = map(args) do a
        ncodeunits(a) > ARG_LIMIT || return a
        f = tempname() * ".txt"; write(f, a); push!(files, f)
        "@" * f
    end
    errfile = tempname()
    out = try
        read(pipeline(ignorestatus(ferratica_cmd(args)); stderr = errfile), String)
    finally
        foreach(f -> rm(f; force = true), files)
        get(ENV, "BENCH_DEBUG", "0") == "1" && isfile(errfile) && print(stderr, read(errfile, String))
    end
    complaint = try String(first(split(read(errfile, String), '\n'))) catch; "" end
    rm(errfile; force = true)
    get(ENV, "BENCH_DEBUG", "0") == "1" && (println(stderr, "--- ferratica ", join(args, " "), "\n", out); flush(stderr))
    out, complaint
end

# The values of a printed answer at points, each a list of (name, value) binding the variable and the parameters:
# one value per point, or nothing where the program gives none (a pole, a function it does not evaluate)
function evalf(answer::AbstractString, var::AbstractString, points)
    isempty(points) && return Any[]
    file = tempname() * ".json"
    number(v) = "[" * repr(Float64(real(v))) * ", " * repr(Float64(imag(v))) * "]"
    write(file, "[" * join(("{" * join(("\"$n\": " * number(v) for (n, v) in pt), ", ") * "}" for pt in points), ", ") * "]")
    # `--` ends the flags: an answer that starts with a minus sign is not read as one
    txt, _ = try
        run_ferratica([["evalf"]; isempty(var) ? String[] : ["--variable", String(var)]; ["--eval-points", file, "--", String(answer)]])
    finally
        rm(file; force = true)
    end
    r = try json(txt) catch; nothing end
    vs = r isa Dict ? get(r, "values", nothing) : nothing
    (vs isa Vector && length(vs) == length(points)) || return Any[nothing for _ in points]
    map(vs) do v
        (v isa Dict && haskey(v, "re") && haskey(v, "im")) || return nothing
        re, im_ = tryparse(Float64, string(v["re"])), tryparse(Float64, string(v["im"]))
        (re === nothing || im_ === nothing || !isfinite(re) || !isfinite(im_)) ? nothing : complex(re, im_)
    end
end

# `points` are the check points: (key of the point, bindings); with `nothing`, the values are asked on demand (EVAL)
function integrate(expr::String, var::String, points = Any[])
    # the integrand follows `--`, so that one starting with a minus sign (-csc(e+f*x)^2, bench F case 234) is not
    # read as a flag
    log_input!("ferratica integrate -- \"$expr\" $var --output json")
    txt, complaint = run_ferratica(["integrate", "--", expr, var, "--output", "json"])
    answer_ns = time_ns()
    r = try json(txt) catch; nothing end
    answer = r isa Dict ? strip(string(get(r, "answer", ""))) : ""
    if !(r isa Dict) || get(r, "status", "error") == "error" || isempty(answer)
        # without an answer, the program's own message
        said = r isa Dict && haskey(r, "error") ? string(r["error"]) : strip(replace(txt, "\n" => " ") * " " * complaint)
        error("ferratica gave no answer: " * first(said, 300))
    end
    note = string(get(r, "note", ""))
    t = get(r, "elapsed_seconds", NaN)
    elapsed = t isa Float64 ? t : NaN
    if !(r["status"] == "antiderivative" && solved_text(answer))
        line = "∫ $expr d$var = $answer"
        notify_answer(line, answer_ns)
        return FerAnswer(line, false, note, elapsed, answer_ns, Dict{Any,ComplexF64}())
    end
    notify_answer(answer, answer_ns)
    points === nothing && return FerAnswer(answer, true, note, elapsed, answer_ns, nothing)
    values = Dict{Any,ComplexF64}()
    for ((key, _), v) in zip(points, evalf(answer, var, [pt for (_, pt) in points]))
        v === nothing || (values[key] = v)
    end
    FerAnswer(answer, true, note, elapsed, answer_ns, values)
end

# ---- benches F and H: integration of the Maple-like text ----------------------------------------------------------------
check_points(integrand, params) =
    integration_points(params, Main.FPOINTS, Main.complex_sample_enabled(integrand, params), Main.FCOMPLEX_POINT)
function INTEGRATE_TEXT(integrand::String, var::String, params = Main.FPARAMS)
    used(p) = [(fer_text(string(k)), ComplexF64(v)) for (k, v) in p if occursin(Regex("\\b$k\\b"), integrand)]
    pts = [(point_key(xv, p), [(fer_text(var), xv); used(p)]) for (xv, p) in check_points(integrand, params)]
    integrate(fer_text(integrand), fer_text(var), pts)
end

# ---- expressions of the problem files (benches B and D build them with Julia operators on VAR) --------------------
struct BX
    s::String
end
Base.string(x::BX) = x.s
Base.show(io::IO, x::BX) = print(io, x.s)
bx(x::BX) = "(" * x.s * ")"
bx(x::Integer) = x < 0 ? "($x)" : string(x)
bx(x::Rational) = "(" * string(numerator(x)) * "/" * string(denominator(x)) * ")"
# the program reads 2e-3 as 2*e - 3: a float is sent as a plain decimal or not at all
function bx(x::AbstractFloat)
    isinf(x) && return x > 0 ? "oo" : "(-oo)"
    isinteger(x) && abs(x) < 1e15 && return bx(Int(x))
    t = repr(Float64(x))
    occursin('e', t) && error("ferratica: no notation for the number $t")
    x < 0 ? "($t)" : t
end
bx(x::AbstractString) = "(" * x * ")"
for (op, sym) in ((:+, "+"), (:-, "-"), (:*, "*"), (:/, "/"), (:^, "^"), (://, "/"))
    @eval Base.$op(a::BX, b::BX) = BX(bx(a) * $sym * bx(b))
    @eval Base.$op(a::BX, b::Number) = BX(bx(a) * $sym * bx(b))
    @eval Base.$op(a::Number, b::BX) = BX(bx(a) * $sym * bx(b))
end
Base.:-(a::BX) = BX("-" * bx(a))
Base.:+(a::BX) = a
for (f, name) in ((:sin, "sin"), (:cos, "cos"), (:tan, "tan"), (:exp, "exp"), (:log, "log"), (:sqrt, "sqrt"),
                  (:sinh, "sinh"), (:cosh, "cosh"), (:tanh, "tanh"), (:asin, "arcsin"), (:acos, "arccos"),
                  (:atan, "arctan"), (:abs, "abs"))
    @eval Base.$f(a::BX) = BX($name * "(" * a.s * ")")
end
const VAR = Dict{Symbol,Any}(s => BX(fer_text(string(s))) for s in (:x, :y, :z, :u, :v, :w, :a, :b, :c, :s, :t, :k, :n, :d,
                                                                    :e, :f, :g, :h, :m, :p, :q, :r, :j, :i, :A, :B, :C,
                                                                    :D, :F))
VAR[:pi] = BX("pi")
arg(a::BX) = a.s
arg(a::FerAnswer) = a.text
arg(a::AbstractString) = String(a)
arg(a::Number) = bx(a)

# ---- benches B, D and I: the algebra subcommands ----------------------------------------------------------------------
# `ferratica CMD FLAGS... --output json -- ARGS...`: the JSON object of an operation the program carried out.
# One it declines (status `unsupported`) is unsolved (declined_error of lib/common.jl); one it cannot read is an error.
function algebra_json(cmd::String, args::Vector{String}; flags::Vector{String} = String[])
    log_input!("ferratica " * join([cmd; flags; "--output"; "json"; "--"; ("\"$a\"" for a in args)...], " "))
    txt, complaint = run_ferratica([cmd; flags; "--output"; "json"; "--"; args])
    answer_ns = time_ns()
    r = try json(txt) catch; nothing end
    r isa Dict || error("ferratica gave no answer: " * first(strip(replace(txt, "\n" => " ") * " " * complaint), 300))
    status = get(r, "status", "error")
    said = first(string(get(r, "error", "")), 300)
    status == "unsupported" && error("ferratica: unsupported operation: " * said)
    status == "ok" || error("ferratica gave no answer: " * said)
    t = get(r, "elapsed_seconds", NaN)
    r, (t isa Float64 ? t : NaN), answer_ns
end
function algebra(cmd::String, args...; flags::Vector{String} = String[])
    r, elapsed, answer_ns = algebra_json(cmd, String[arg(a) for a in args]; flags = flags)
    algebra_answer(strip(string(get(r, "result", ""))), elapsed, answer_ns)
end
# a list of the JSON object (solutions, basis), each element an answer
function algebra_list(field::String, cmd::String, args...; flags::Vector{String} = String[])
    r, elapsed, answer_ns = algebra_json(cmd, String[arg(a) for a in args]; flags = flags)
    free = String[string(p) for p in get(r, "parameters", Any[])]
    [algebra_answer(string(s), elapsed, answer_ns; free = free) for s in get(r, field, Any[])]
end

# "unit" and the irreducible factors with their multiplicities
function FACTOR(f)
    r, elapsed, answer_ns = algebra_json("factor", [arg(f)])
    (algebra_answer(string(r["unit"]), elapsed, answer_ns),
     [(algebra_answer(string(g["factor"]), elapsed, answer_ns), Int(g["multiplicity"])) for g in r["factors"]])
end
# The general solution of an equation with infinitely many solutions comes with its integer parameter (cos(x) = 1/2:
# 2*n*pi + 1/3*pi and 2*n*pi - 1/3*pi); the value of such a solution is taken at parameter 0 (EVAL) unless the check
# gives the parameter a value.
SOLVE(lhs, r, x) = algebra_list("solutions", "solve", bx(lhs) * " = " * arg(r), x)
# `diophantine a b c` takes the coefficients of a*u + b*v = c: they are the program's values of the left-hand side at
# (1, 0) and (0, 1)
function DIOPHANTINE(lhs, r, u, v, k)
    cs = evalf(arg(lhs), u.s, [[(u.s, 1.0), (v.s, 0.0)], [(u.s, 0.0), (v.s, 1.0)]])
    all(c -> c !== nothing && isinteger(real(c)) && iszero(imag(c)), cs) || error("ferratica: no integer coefficients read from $(arg(lhs))")
    a, b = (string(Int(real(c))) for c in cs)
    sols = algebra_list("solutions", "diophantine", a, b, string(Int(r)))
    length(sols) == 2 || return nothing
    (sols[1], sols[2], isempty(sols[1].free) ? "k" : first(sols[1].free))
end
# y' = f(y) with y(0) = y0: the equation is written with the name of the unknown, as `dsolve` reads it
DESOLVE_IVP(lhs, rhsf, y, t, y0) =
    algebra("dsolve", String(lhs) * " = " * rhsf(BX(String(y))).s, String(y), t; flags = ["--ic", "$y(0) = " * arg(y0)])
# Bench G: the reduced Gröbner basis (degrevlex) of polynomials given as text, over Q (p == 0) or GF(p); the basis as
# the program prints it, with the time of the computation
struct FerBasis
    polys::Vector{String}
    elapsed::Float64
end
Base.string(b::FerBasis) = string(b.polys)
Base.length(b::FerBasis) = length(b.polys)
Base.iterate(b::FerBasis, st...) = iterate(b.polys, st...)
Base.isempty(b::FerBasis) = isempty(b.polys)
function GROEBNER(polys::Vector{String}, vars::Vector{String}, p::Int)
    flags = ["--vars", join(vars, ","), "--order", "degrevlex"]
    p == 0 || append!(flags, ["--modulus", string(p)])
    r, elapsed, _ = algebra_json("groebner", [replace(s, "//" => "/") for s in polys]; flags = flags)
    FerBasis(String[string(g) for g in get(r, "basis", Any[])], elapsed)
end
# bench D: the polynomials are expressions built on VAR
GROEBNER(F, vars) = algebra_list("basis", "groebner", F...; flags = ["--vars", join((v.s for v in vars), ",")])
matrix(M) = "[" * join(("[" * join((arg(e) for e in row), ",") * "]" for row in M), ",") * "]"
function IFACTOR(n)
    r, _, _ = algebra_json("factorint", [string(n)])
    [parse(BigInt, string(g["factor"])) => Int(g["multiplicity"]) for g in r["factors"]]
end

# ---- bench I: text operations -------------------------------------------------------------------------------------------
EXPAND_TEXT(s) = algebra("expand", fer_text(s))
# expand, then differentiate: two processes, the time is their sum
function EXPAND_DIFF_TEXT(s, v)
    e = algebra("expand", fer_text(s))
    d = algebra("diff", e.text, fer_text(v))
    FerAnswer(d.text, true, "", e.elapsed + d.elapsed, d.answer_ns, nothing)
end
SERIES_TEXT(s, v, x0, nn) = algebra("series", fer_text(s), fer_text(v), x0, string(nn))
SUBS_TEXT(s, rs) = algebra("subs", fer_text(s), (fer_text(l) * "=" * fer_text(r) for (l, r) in rs)...)
function EVAL_TEXT(s, pt)
    log_input!("ferratica evalf --eval-points FILE -- \"$(fer_text(s))\"")
    v = only(evalf(fer_text(s), "", [[(fer_text(string(k)), x) for (k, x) in pt]]))
    v === nothing ? nothing : (abs(imag(v)) < 1e-12 ? real(v) : v)
end
# the compiled function: compiled once, then called at every point; the warm time is the time of the calls
struct CodegenAnswer
    values::Vector{Any}
    elapsed::Float64
    text::String
end
Base.string(c::CodegenAnswer) = c.text
function CODEGEN_TEXT(s, vars, points)
    file = tempname() * ".json"
    write(file, "[" * join(("[" * join((repr(Float64(v)) for v in p), ", ") * "]" for p in points), ", ") * "]")
    r, _, _ = try
        algebra_json("compile", [fer_text(s)]; flags = ["--vars", join((fer_text(v) for v in vars), ","), "--points", file])
    finally
        rm(file; force = true)
    end
    vals = Any[v === nothing ? NaN : v for v in r["values"]]
    CodegenAnswer(vals, Float64(r["eval_seconds"]),
                  "bytecode: $(length(vals)) calls in $(r["eval_seconds"]) s, compiled in $(r["compile_seconds"]) s")
end

const OPS = Dict{Symbol,Any}(
    :integrate_text => INTEGRATE_TEXT,
    :expand_text => EXPAND_TEXT, :expand_diff_text => EXPAND_DIFF_TEXT, :series_text => SERIES_TEXT,
    :subs_text => SUBS_TEXT, :eval_text => EVAL_TEXT, :codegen_text => CODEGEN_TEXT,
    :expand => f -> algebra("expand", f), :factor => FACTOR, :integrate => (f, x) -> integrate(f.s, x.s, nothing),
    :simplify => f -> algebra("simplify", f), :solve => SOLVE, :diophantine => DIOPHANTINE,
    :desolve_ivp => DESOLVE_IVP, :ztrans => (f, n, z) -> algebra("ztrans", f, n, z),
    :laplace => (f, t, s) -> algebra("laplace", f, t, s), :ilaplace => (F, s, t) -> algebra("ilaplace", F, s, t),
    :partfrac => (f, x) -> algebra("apart", f, x),
    :limit => (f, x, a) -> algebra("limit", f, x, a),
    :series => (f, x, n) -> algebra("series", f, x, 0, string(n)),
    :sum => (f, k, lo, hi) -> algebra("sum", f, k, lo, hi),
    :gcd => (p, q) -> algebra("gcd", p, q), :resultant => (p, q, x) -> algebra("resultant", p, q, x),
    :discriminant => (p, x) -> algebra("discriminant", p, x),
    :groebner => GROEBNER,
    :det => M -> algebra("det"; flags = ["--matrix", matrix(M)]),
    :eigenvals => M -> algebra_list("solutions", "eigenvalues"; flags = ["--matrix", matrix(M)]),
    :ifactor => IFACTOR,
    :assume_simplify => (f, x) -> algebra("simplify", f; flags = ["--assume", x.s * " > 0"]),
    :trigsimp => f -> algebra("trigsimp", f),
    :cfactor => f -> algebra("factor", f; flags = ["--complex"]),
)

# ---- values -----------------------------------------------------------------------------------------------------------
# F and H: the program's values at the check points, by point and parameters, and no value elsewhere.
# B, D and I: the value is asked to `evalf` at the point of the check, once per answer and point.
const EVALS = Dict{Tuple{String,Vector{Pair{String,ComplexF64}}},Any}()
function EVAL(ex, vals)
    ex isa Number && return ex
    (ex isa FerAnswer || ex isa BX) || return nothing
    if ex isa FerAnswer
        ex.solved || return nothing
        ex.values === nothing || return point_value(ex.values, vals)
    end
    bound = Dict{String,ComplexF64}(fer_text(string(k)) => ComplexF64(v) for (k, v) in vals)
    ex isa FerAnswer && foreach(p -> get!(bound, p, 0.0), ex.free)
    key = (string(ex), sort!(collect(bound); by = first))
    get!(EVALS, key) do
        v = try only(evalf(string(ex), "", [collect(bound)])) catch; nothing end
        v === nothing ? nothing : (abs(imag(v)) < 1e-14 ? real(v) : v)
    end
end

# top-level terms of the printed answer
function NTERMS(ex)
    s = string(ex); depth = 0; n = 1
    for (i, c) in pairs(s)
        c in ('(', '[', '{') && (depth += 1); c in (')', ']', '}') && (depth -= 1)
        depth == 0 && c in ('+', '-') && i > 1 && s[prevind(s, i)] == ' ' && (n += 1)
    end
    n
end
NFACTORS(ex) = (depth = 0; n = 1; for c in string(ex); c in "([{" && (depth += 1); c in ")]}" && (depth -= 1); (c == '*' && depth == 0) && (n += 1); end; n)
IS_EXACT(ex) = !occursin(r"\d\.\d", string(ex))
# a verdict in place of an antiderivative, or an answer with an unevaluated part
UNSOLVED(op, out) = (out isa FerAnswer && !out.solved) || (out isa FerBasis && isempty(out.polys)) || (out isa AbstractString && !solved_text(out))
CLEARCACHE() = nothing
# the revision the binary was built from (`--version`; `+dirty` marks a build from a modified tree), its date as the
# Go toolchain recorded it when there is one to read it, and the checksum of the binary
function VERSIONS()
    path = something(Sys.which(FERRATICA), FERRATICA)
    rev = try strip(read(pipeline(`$path --version`; stderr = devnull), String)) catch; "" end
    info = try read(pipeline(`go version -m $path`; stderr = devnull), String) catch; "" end
    m = match(r"build\s+vcs\.time=(\S+)", info)
    # `--version` prints a release (v0.1.4) or, for a build between releases, the commit
    kind = occursin(r"^[0-9a-f]{40}", rev) ? "revision" : "version"
    v = isempty(rev) ? "revision unknown" : "$kind $rev" * (m === nothing ? "" : " ($(m[1]))")
    sha = try first(split(read(`sha256sum $path`, String))) catch; "unknown" end
    ["Ferratica" => v, "ferratica binary sha256" => sha]
end
