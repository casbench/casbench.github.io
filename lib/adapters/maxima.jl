# Maxima adapter (bench F), as a subprocess: one `maxima --very-quiet --batch`
# per case, which integrates the translated integrand, prints the answer in
# one line and the numeric value of the answer at the six points the check
# needs (x0 ± h for the three x0, every parameter at its fixed value). EVAL
# then only looks those values up, so the check stays the generic one.
#
# Needs `maxima` on PATH (the Nix toolchain provides it).
const SYSTEM = "Maxima"
const VAR = Dict{Symbol,Any}()

isdefined(Main, :Mapleish) || include(joinpath(@__DIR__, "..", "mapleish.jl"))

const MAXIMA = get(ENV, "MAXIMA", "maxima")
const CASE_LIMIT = get(ENV, "BENCH_CASE_TIMEOUT", "600")   # seconds; a subprocess never outlives the case

struct MaximaAnswer
    text::String                       # the antiderivative as Maxima prints it (1D)
    values::AbstractDict               # point_key(x, params) => numeric value of the answer at the check points
    elapsed::Float64                   # seconds of the integrate call inside Maxima
    answer_ns::UInt64                  # monotonic timestamp when answer was received
    asked::Bool                        # Maxima asked about the parameters: answered with the first set's values
end
const REPEATS = 1                      # one process per case; the warm time is the in-process time
Base.string(a::MaximaAnswer) = a.text

# points of the check (FPOINTS, h, the complex stencil and the second parameter set: lib/common.jl, integration_points)
check_points(integrand, params) =
    integration_points(params, Main.check_xs(integrand, params), Main.complex_sample_enabled(integrand, params), Main.FCOMPLEX_POINT)
maxima_point(z) = iszero(imag(z)) ? string(real(z)) : "(" * string(real(z)) * "+(" * string(imag(z)) * ")*%i)"
# only the parameters the integrand uses
param_list(integrand, params) = ["$k=$(v)" for (k, v) in params if Mapleish.uses_parameter(k, integrand)]
# the answer `res_` with the functions of a parameter set put in for the undefined f and g (lib/mapleish.jl, stand_in):
# first the orders of derivatives that are parameters, then the functions, then the derivatives are taken
function with_functions(integrand, p)
    orders = join(("$k=$(Int(p[k]))" for k in Mapleish.symbolic_orders(integrand)), ",")
    fs = join(("$f=lambda([x],$(Mapleish.stand_in(f, Int(p[Mapleish.FUNCTIONS]), :maxima)))" for f in ("f", "g")), ",")
    "if freeof(nounify(integrate),res_) then block([v_: subst([$fs],subst([$orders],res_))], ev(v_,nouns)) else res_"
end

function run_maxima(script::String)
    cmd = pipeline(`timeout -k 5 $CASE_LIMIT $MAXIMA --very-quiet --batch-string=$script`; stderr=devnull)
    io = open(cmd, "r")
    lines = String[]
    answer_ns = UInt64(0)
    try
        for line in eachline(io)
            push!(lines, line)
            if answer_ns == 0 && occursin("<<ANS>>", line)
                answer_ns = time_ns()
                m = match(r"<<ANS>>\s*(.*)", line)
                m === nothing || notify_answer(strip(m[1]), answer_ns)
            end
        end
    finally
        close(io)
    end
    txt = join(lines, "\n")
    get(ENV, "BENCH_DEBUG", "0") == "1" && (println(stderr, "--- maxima output\n", txt); flush(stderr))
    txt, answer_ns
end

function INTEGRATE_TEXT(integrand::String, var::String, params = Main.FPARAMS)
    f = Mapleish.translate(integrand, :maxima)
    xs = check_points(integrand, params)
    # the batch echoes its input: the markers are assembled by concat so that they only occur in the output
    plist = param_list(integrand, params)
    # the sign of each parameter is assumed as its fixed value has it (a > 0, or m < 0 for a negative candidate value)
    signs = ["$k$(v > 0 ? ">" : "<")0" for (k, v) in params if v != 0 && Mapleish.uses_parameter(k, integrand)]
    assumptions = isempty(signs) ? "" : "assume(" * join(signs, ",") * ")\$"
    # questions Maxima asks in batch mode (asksign, askinteger, ...) are answered by an oracle that evaluates the
    # expression asked about at the fixed values of the parameters and at x = 0.57 (the middle check point)
    subst = join(["$k=$(v)" for (k, v) in params] ∪ ["x=0.57"], ",")
    oracle = ["oracle_(e_, t_) := block([v_], print(concat(\"<<AS\", \"K>>\")), v_: errcatch(float(subst([$subst], e_))), " *
              "if length(v_) = 0 or not numberp(first(v_)) then (if ssearch(\"integer\", t_) # false or ssearch(\"even\", t_) # false or ssearch(\"odd\", t_) # false then 'no else 'pos) " *
              "else block([w_: first(v_)], if ssearch(\"integer\", t_) # false then (if integerp(w_) then 'yes else 'no) " *
              "elseif ssearch(\"even\", t_) # false then (if evenp(w_) then 'yes else 'no) elseif ssearch(\"odd\", t_) # false then (if oddp(w_) then 'yes else 'no) " *
              "elseif ssearch(\"zero or nonzero\", t_) # false then (if w_ = 0 then 'zero else 'nonzero) " *
              "else (if w_ > 0 then 'pos elseif w_ < 0 then 'neg else 'zero)))\$",
              ":lisp (defun retrieve (msg flag &aux tem) (declare (ignore flag tem)) (let ((e (find-if-not #'stringp (cdr msg))) (text (apply #'concatenate 'string (mapcar (lambda (z) (if (stringp z) z \"\")) (cdr msg))))) (mfuncall '\$oracle_ e text)))"]
    lines = ["display2d:false\$", "ratprint:false\$", "linel:1000000\$", oracle..., assumptions, "t0_: elapsed_real_time()\$",
             "res_: errcatch(integrate($f, $var))\$", "res_: if length(res_) = 0 then 'maxima_error else first(res_)\$",
             "print(concat(\"<<T\", \"IME>>\"), string(float(elapsed_real_time() - t0_)))\$",
             "print(concat(\"<<AN\", \"S>>\"), string(res_))\$", ":lisp (finish-output)"]
    functions = haskey(params, Mapleish.FUNCTIONS)
    functions && for p in unique(last.(xs))
        push!(lines, "res$(Int(p[Mapleish.FUNCTIONS]))_: $(with_functions(integrand, p))\$")
    end
    for (i, (xv, p)) in enumerate(xs)
        res = functions ? "res$(Int(p[Mapleish.FUNCTIONS]))_" : "res_"
        args = join(["$var=$(maxima_point(xv))"; param_list(integrand, p); "numer"], ",")
        push!(lines, "print(concat(\"<<V\", $i, \">>\"), string(float(rectform(ev($res, $args)))))\$")
    end
    log_input!(join(lines, "\n"))
    txt, answer_ns = run_maxima(join(lines, "\n"))
    m = match(r"<<ANS>>\s*(.*)", txt)
    m === nothing && error("maxima gave no answer: " * first(txt, 200))
    ans = strip(m[1])
    vals = Dict{Any,ComplexF64}()
    for (i, (xv, p)) in enumerate(xs)
        mv = match(Regex("<<V$i>>\\s*(.*)"), txt)
        mv === nothing && continue
        v = parse_maxima_number(strip(mv[1]))
        v === nothing || (vals[point_key(xv, p)] = v)
    end
    mt = match(r"<<TIME>>\s*([0-9.eE+-]+)", txt)
    # a question answered before the answer was printed conditioned it on the first set (lib/integration_check.jl)
    head = something(findfirst("<<ANS>>", txt), 1:length(txt))
    asked = occursin("<<ASK>>", txt[1:first(head)])
    MaximaAnswer(ans, vals, mt === nothing ? NaN : parse(Float64, mt[1]), answer_ns, asked)
end

# "1.234", "-5.6e-3", "1.2*%i+3.4", "3.4-1.2*%i", "%i*1.2"
function parse_maxima_number(s::AbstractString)
    s = replace(s, " " => "")
    occursin(r"^[+-]?\d+(\.\d*)?([eE][+-]?\d+)?$", s) && return ComplexF64(parse(Float64, s))
    m = match(r"^([+-]?\d+(?:\.\d*)?(?:[eE][+-]?\d+)?)?([+-]\d*(?:\.\d*)?(?:[eE][+-]?\d+)?)\*%i$", s)
    if m !== nothing
        re = m[1] === nothing ? 0.0 : parse(Float64, m[1])
        ims = m[2]; ims in ("+", "-") && (ims *= "1")
        return ComplexF64(re, parse(Float64, ims))
    end
    m = match(r"^([+-]?\d*(?:\.\d*)?(?:[eE][+-]?\d+)?)\*%i([+-]\d+(?:\.\d*)?(?:[eE][+-]?\d+)?)$", s)
    if m !== nothing
        return ComplexF64(parse(Float64, m[2]), parse(Float64, m[1] in ("", "+", "-") ? m[1] * "1" : m[1]))
    end
    nothing
end

const OPS = Dict{Symbol,Any}(:integrate_text => INTEGRATE_TEXT)
EVAL(ex, vals) = ex isa MaximaAnswer ? point_value(ex.values, vals) : (ex isa Number ? ex : nothing)
NTERMS(ex) = 1
NFACTORS(ex) = 1
# the first answer reaches the worker as text (notify_answer), the final one as an answer object: both are judged, so
# that the provisional record of an interrupted case is unsolved too (2026-12-05: with the object only, 46 bench H
# cases of Compute Engine stayed "unverified" after 51bb8e1)
UNSOLVED(op, out) = (out isa MaximaAnswer || out isa AbstractString) && occursin(r"integrate\(|'integrate|maxima_error", string(out))
CLEARCACHE() = nothing
function VERSIONS()
    v = try
        strip(read(`$MAXIMA --version`, String))
    catch
        "unknown"
    end
    ["Maxima" => replace(v, r"^Maxima\s*" => "")]
end

function VERIFY_INTEGRAL_COMMAND(answer::String, integrand::String, var::String)
    f = Mapleish.translate(integrand, :maxima)
    join(["display2d:false\$", "linel:1000000\$",
          "res_:ratsimp(radcan(diff((" * answer * ")," * var * ")-(" * f * ")))\$",
          "print(concat(\"<<RE\",\"S>>\"),string(res_))\$"], "\n")
end
function VERIFY_INTEGRAL(answer::String, integrand::String, var::String)
    txt, _ = run_maxima(VERIFY_INTEGRAL_COMMAND(answer, integrand, var))
    m = match(r"<<RES>>\s*(.*)", txt)
    m === nothing ? "" : strip(m[1])
end
OPS[:VERIFY_INTEGRAL] = VERIFY_INTEGRAL
