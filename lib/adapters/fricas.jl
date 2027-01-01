# FriCAS adapter (bench F), as a subprocess: one `fricas -nosman` per case,
# fed a script that integrates the translated integrand, prints the answer in
# input syntax (`unparse`) and the complex numeric value of the answer at the
# six points the check needs. EVAL looks those values up (see maxima.jl).
#
# Needs `fricas` on PATH (the Nix toolchain provides it).
const SYSTEM = "FriCAS"
const VAR = Dict{Symbol,Any}()

isdefined(Main, :Mapleish) || include(joinpath(@__DIR__, "..", "mapleish.jl"))

const FRICAS = get(ENV, "FRICAS", "fricas")
const CASE_LIMIT = get(ENV, "BENCH_CASE_TIMEOUT", "600")   # seconds; a subprocess never outlives the case

struct FricasAnswer
    text::String
    values::AbstractDict                 # point_key(x, params) => value at the check points
    answer_ns::UInt64
    alternatives::Vector{FricasAnswer}     # the forms of a list answer, each with its values (lib/integration_check.jl)
end
FricasAnswer(text, values, answer_ns) = FricasAnswer(text, values, answer_ns, FricasAnswer[])
const REPEATS = 1                      # one process per case
Base.string(a::FricasAnswer) = a.text

# points of the check, with the second parameter set (lib/common.jl, integration_points)
check_points(integrand, params) =
    integration_points(params, Main.check_xs(integrand, params), Main.complex_sample_enabled(integrand, params), Main.FCOMPLEX_POINT)
fricas_point(z, cplx) = iszero(imag(z)) ? "($(real(z))$(cplx ? "::Complex Float" : "::Float"))" :
    "complex($(real(z))::Float,$(imag(z))::Float)"
# only the parameters the integrand uses (D is FriCAS's differentiation operator, F and others are fine as symbols)
# values substituted as Complex Float, so that a logarithm or a root of a negative value evaluates instead of raising
param_list(xv, integrand, params, cplx) = (ty = cplx ? "::Complex Float" : "::Float";
    join([["$k = ($(v)$ty)" for (k, v) in params if Mapleish.uses_parameter(k, integrand)]; "x = $(fricas_point(xv, cplx))"], ", "))

# undefined functions: f declared as an operator, and the functions of a parameter set (lib/mapleish.jl, stand_in) put in
# for it in an answer. The values are asked for `casbench<name><choice>` then.
operators(integrand) = ["$f := operator '$f" for f in Mapleish.undefined_functions(integrand)]
function with_functions(expr, integrand, p)
    for f in Mapleish.undefined_functions(integrand)
        expr = "eval($expr, '$f, (x:EXPR INT):EXPR INT +-> $(Mapleish.stand_in(f, Int(p[Mapleish.FUNCTIONS]), :fricas)))"
    end
    expr
end

function run_fricas(script::String)
    cmd = pipeline(`timeout -k 5 $CASE_LIMIT $FRICAS -nosman -eval ")read $(script) )quiet" -eval ")quit"`; stderr=devnull)
    io = open(cmd, "r")
    lines = String[]
    answer_ns = UInt64(0)
    try
        for line in eachline(io)
            push!(lines, line)
            if answer_ns == 0 && occursin("<<DONE>>", line)
                answer_ns = time_ns()
                answer = marker_text(join(lines, "\n"), "<<ANS>>")
                answer === nothing || notify_answer(answer, answer_ns)
            end
        end
    finally
        close(io)
    end
    txt = join(lines, "\n")
    get(ENV, "BENCH_DEBUG", "0") == "1" && (println(stderr, "--- fricas script\n", read(script, String), "--- fricas output\n", txt); flush(stderr))
    txt, answer_ns
end

# The script's own names carry a `casbench` prefix: a name that is also a parameter of the integrand (f, F, r, ...)
# would replace that parameter in everything evaluated after it (test/fricas_names.jl).
function INTEGRATE_TEXT(integrand::String, var::String, params = Main.FPARAMS)
    f = Mapleish.translate(integrand, :fricas)
    xs = check_points(integrand, params)
    lines = [")set message autoload off", ")set message type off", ")set output algebra off", ")set output length 245", ")set break resume",
             operators(integrand)..., "casbenchf := $f", "casbenchres := integrate(casbenchf, $var)",
             "output(concat(\"<<ANS>>\", unparse(casbenchres::InputForm)))",
             "output(concat(\"<<DO\", \"NE>>\"))", ")lisp (finish-output)"]
    functions = haskey(params, Mapleish.FUNCTIONS)
    functions && for p in unique(last.(xs))
        push!(lines, "casbenchres$(Int(p[Mapleish.FUNCTIONS])) := " * with_functions("casbenchres", integrand, p))
    end
    for (i, (xv, p)) in enumerate(xs)
        res = functions ? "casbenchres$(Int(p[Mapleish.FUNCTIONS]))" : "casbenchres"
        # real values first (an Expression Integer evaluates cleanly), complex ones second (logarithms of negative values);
        # with )set break resume an error in one line does not stop the next
        push!(lines, "casbenchv$i := complexNumeric(eval($res, [$(param_list(xv, integrand, p, false))]))")
        push!(lines, "output(concat(\"<<V$i>>\", unparse(casbenchv$i::InputForm)))")
        push!(lines, "casbenchw$i := complexNumeric(eval($res, [$(param_list(xv, integrand, p, true))]))")
        push!(lines, "output(concat(\"<<W$i>>\", unparse(casbenchw$i::InputForm)))")
    end
    path = tempname() * ".input"
    write(path, join(lines, "\n") * "\n")
    log_input!(join(lines, "\n"))
    txt, answer_ns = try
        run_fricas(path)
    finally
        rm(path; force = true)
    end
    ans = marker_text(txt, "<<ANS>>")
    ans === nothing && error("fricas gave no answer: " * last(strip(replace(txt, "\n" => " ")), 200))
    vals = Dict{Any,ComplexF64}()
    for (i, (xv, p)) in enumerate(xs)
        for mk in ("<<V$i>>", "<<W$i>>")
            mv = marker_text(txt, mk)
            mv === nothing && continue
            v = parse_fricas_number(mv)
            v === nothing && continue
            vals[point_key(xv, p)] = v
            break
        end
    end
    alts = startswith(ans, "[") ? list_forms(ans, integrand, params, xs) : FricasAnswer[]
    FricasAnswer(ans, vals, answer_ns, alts)
end

# the top-level elements of a printed list "[a, f(b, c)]"
function list_elements(s::AbstractString)
    body = strip(s)[2:end-1]; out = String[]; depth = 0; start = 1
    for (i, c) in pairs(body)
        c in ('(', '[') && (depth += 1)
        c in (')', ']') && (depth -= 1)
        if c == ',' && depth == 0
            push!(out, strip(body[start:prevind(body, i)])); start = nextind(body, i)
        end
    end
    push!(out, strip(body[start:end]))
    out
end

# A list answer (one antiderivative per case of a parameter's sign) is evaluated form by form in a second FriCAS
# process, after the answer (the measured time is not changed), reading the printed list back: integrate's own
# result is typed by the integrand (a polynomial is not an Expression), so the first script cannot index it.
function list_forms(ans::AbstractString, integrand, params, xs)
    forms = list_elements(ans)
    length(forms) > 1 || return FricasAnswer[]
    lines = [")set message autoload off", ")set message type off", ")set output algebra off", ")set output length 245", ")set break resume",
             operators(integrand)..., "casbenchl : List(Expression(Integer)) := $ans"]
    functions = haskey(params, Mapleish.FUNCTIONS)
    functions && for k in eachindex(forms), p in unique(last.(xs))
        push!(lines, "casbenchl$(k)_$(Int(p[Mapleish.FUNCTIONS])) := " * with_functions("casbenchl.$k", integrand, p))
    end
    for k in eachindex(forms), (i, (xv, p)) in enumerate(xs)
        form = functions ? "casbenchl$(k)_$(Int(p[Mapleish.FUNCTIONS]))" : "casbenchl.$k"
        push!(lines, "casbenchv$(i)_$k := complexNumeric(eval($form, [$(param_list(xv, integrand, p, false))]))")
        push!(lines, "output(concat(\"<<V$(i)_$(k)>>\", unparse(casbenchv$(i)_$k::InputForm)))")
        push!(lines, "casbenchw$(i)_$k := complexNumeric(eval($form, [$(param_list(xv, integrand, p, true))]))")
        push!(lines, "output(concat(\"<<W$(i)_$(k)>>\", unparse(casbenchw$(i)_$k::InputForm)))")
    end
    path = tempname() * ".input"
    write(path, join(lines, "\n") * "\n")
    txt = try
        first(run_fricas(path))
    finally
        rm(path; force = true)
    end
    alts = FricasAnswer[]
    for (k, form) in enumerate(forms)
        vals = Dict{Any,ComplexF64}()
        for (i, (xv, p)) in enumerate(xs)
            for mk in ("<<V$(i)_$(k)>>", "<<W$(i)_$(k)>>")      # the real evaluation first, as for a single answer
                mv = marker_text(txt, mk)
                mv === nothing && continue
                v = parse_fricas_number(mv)
                v === nothing && continue
                vals[point_key(xv, p)] = v
                break
            end
        end
        push!(alts, FricasAnswer(String(form), vals, UInt64(0)))
    end
    alts
end

# the text after a marker, with the continuation lines FriCAS indents joined to it
function marker_text(txt::AbstractString, marker::AbstractString)
    lines = split(txt, '\n')
    j = findfirst(l -> occursin(marker, l), lines)
    j === nothing && return nothing
    out = IOBuffer()
    print(out, strip(lines[j][findfirst(marker, lines[j])[end]+1:end]))
    k = j + 1
    while k <= length(lines) && !isempty(strip(lines[k])) && !occursin("<<", lines[k])
        print(out, strip(lines[k])); k += 1
    end
    String(take!(out))
end

# unparse writes a Float as float(mantissa,exponent,base): m * base^exponent
function fricas_float(s::AbstractString)
    m = match(r"^float\((-?\d+),(-?\d+),(\d+)\)$", s)
    m !== nothing && return Float64(parse(BigInt, m[1]) * (big(1.0) * parse(Int, m[3]))^parse(Int, m[2]))
    parse(Float64, s)
end

# "complex(float(18001,-69,2),float(0,0,2))", "float(3,-1,2)", "1.2", "-5.6E-3"
function parse_fricas_number(s::AbstractString)
    s = replace(s, " " => "", "E" => "e")
    m = match(r"^complex\((float\([^)]*\)|[^,]+),(float\([^)]*\)|[^)]+)\)$", s)
    m !== nothing && return (try ComplexF64(fricas_float(m[1]), fricas_float(m[2])) catch; nothing end)
    try
        ComplexF64(fricas_float(s))
    catch
        return nothing
    end
end

const OPS = Dict{Symbol,Any}(:integrate_text => INTEGRATE_TEXT)
EVAL(ex, vals) = ex isa FricasAnswer ? point_value(ex.values, vals) : (ex isa Number ? ex : nothing)
NTERMS(ex) = 1
NFACTORS(ex) = 1
# the first answer reaches the worker as text (notify_answer), the final one as an answer object: both are judged, so
# that the provisional record of an interrupted case is unsolved too (2026-12-05: with the object only, 46 bench H
# cases of Compute Engine stayed "unverified" after 51bb8e1)
UNSOLVED(op, out) = (out isa FricasAnswer || out isa AbstractString) && occursin(r"integral\(|integrate\(", string(out))
# FriCAS's documented statement that an integral isn't elementary (lib/nonelementary.jl)
STATES_NONELEMENTARY(out, integrand) = out isa FricasAnswer ? Main.fricas_statement(out.text, integrand) : nothing
CLEARCACHE() = nothing
function VERSIONS()
    v = try
        strip(read(pipeline(`$FRICAS -nosman -eval ")version"`; stderr = devnull), String))
    catch
        "unknown"
    end
    # the version line, not the first line of the output: FriCAS may print "Checking for foreign routines ..." first
    # (before 2026-12-05 the recorded version was that line, cut before the number)
    line = something(findfirst(l -> occursin(r"FriCAS\s+\d", l) || occursin(r"[Vv]ersion", l), split(v, '\n')), 0)
    ["FriCAS" => line == 0 ? first(replace(v, "\n" => " "), 80) : strip(split(v, '\n')[line])]
end

function VERIFY_INTEGRAL_COMMAND(answer::String, integrand::String, var::String)
    f = Mapleish.translate(integrand, :fricas)
    join([")set message autoload off", ")set message type off", ")set output algebra off",
          ")set output length 245", ")set break resume", operators(integrand)..., "casbenchf := " * f, "casbenchF := " * answer,
          "casbenchr := simplify(D(casbenchF," * var * ")-casbenchf)", "output(concat(\"<<RES>>\",unparse(casbenchr::InputForm)))"], "\n") * "\n"
end
function VERIFY_INTEGRAL(answer::String, integrand::String, var::String)
    path = tempname() * ".input"
    write(path, VERIFY_INTEGRAL_COMMAND(answer, integrand, var))
    try
        txt, _ = run_fricas(path)
        value = marker_text(txt, "<<RES>>")
        value === nothing ? "" : strip(value)
    finally
        rm(path; force=true)
    end
end
OPS[:VERIFY_INTEGRAL] = VERIFY_INTEGRAL
