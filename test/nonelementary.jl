# "No elementary antiderivative" as an answer of benches F and H (lib/nonelementary.jl). No system is started.
#
#   julia --project=envs/subprocess test/nonelementary.jl F_integration
#   julia --project=envs/subprocess test/nonelementary.jl H_osr
using Test
const BENCH = only(ARGS)
include(joinpath(@__DIR__, "..", "lib", "common.jl"))
using .BenchCommon
include(joinpath(@__DIR__, "..", BENCH, "problems.jl"))
include(joinpath(@__DIR__, "..", "lib", "nonelementary.jl"))
const ROWS = nonelementary_rows(BENCH)

@testset "which texts are elementary" begin
    for s in ("x^m*exp(a*x)", "sqrt(1+sec(x)^2)/arcsinh(c*x)", "log(x)*ln(a)", "2", "-x/(1+abs(x))", "(x)^((n-1))*arccoth(x)")
        @test elementary_text(s)
    end
    for s in ("erf(x)", "x*Ei(x)", "Ci(a+b*x)", "Zeta(0,2,x)", "f(x)", "Derivative(1)(f)(x)", "polylog(2,x)", "Unintegrable(1/x,x)",
              "osr_int(x -> x, x)", "hypergeom([1],[2],x)", "integral(exp(x)/x, x)")
        @test !elementary_text(s)
    end
end

@testset "FriCAS's statement" begin
    f = "exp(x)/x"
    @test fricas_statement("integral(exp(x)/x,x::Symbol)", f) isa String
    @test fricas_statement("integral(exp(x)/x, x)", f) isa String                                # through Sage
    for answer in ("x+integral(exp(x)/x,x::Symbol)", "integral(exp(x)/x,x::Symbol)+integral(1/x,x::Symbol)", "casbenchres", "Ei(x)",
                   "2*integral(exp(x)/x,x::Symbol)", "fricas_error: implementation incomplete", "")
        @test fricas_statement(answer, f) === nothing                                            # about a part, or none
    end
    for g in ("erf(x)/x", "Ei(x)", "Ci(x)*x^m", "Zeta(0,2,x)/x^3", "f(x)*cos(x)")
        @test fricas_statement("integral(g,x::Symbol)", g) === nothing                           # no elementary integrand
    end
end

@testset "what a statement is worth" begin
    proved, fricas, unsettled = ((basis = b, reason = "why") for b in NONELEMENTARY_BASES)
    st(row, known; f = "x^2", system = "") = statement_status(row, known, f, FPARAMS, "says so"; system)
    @test st(proved, "Unintegrable(x^2,x)")[1] == :verified_nonelementary
    s, note = st(fricas, "Unintegrable(x^2,x)"; system = "SymPy")
    @test s == :verified_nonelementary && occursin("basis: FriCAS", note) && !occursin("own word", note)
    @test all(occursin("own word", st(fricas, ""; system)[2]) for system in ("FriCAS", "Sage/FriCAS"))
    @test !occursin("own word", st(proved, ""; system = "FriCAS")[2])
    @test st(unsettled, "")[1] == :unverified
    @test st(nothing, "x^3/3")[1] == :wrong                       # there is an elementary one
    @test st(unsettled, "x^3/3")[1] == :wrong
    @test st(nothing, "erf(x)")[1] == :unsolved                   # a formula in other functions: no answer, and no error
    @test st(nothing, "x^3")[1] == :unsolved                      # the source's formula doesn't verify: no proof of an error
end

# an answer of a system, and its statement or none
struct Statement
    how::Union{String,Nothing}
end
Base.string(::Statement) = "integral(f, x)"
EVAL(::Statement, pt) = nothing
STATES_NONELEMENTARY(out, integrand) = out.how
@testset "an integral returned unevaluated is no statement" begin
    for p in PROBLEMS
        nonelementary_status(ROWS, p, Statement(nothing), "X") === nothing || @test false
    end
    @test true
end

@testset "the table of $BENCH" begin
    ids = [nonelementary_row(p.name) for p in PROBLEMS]
    @test allunique(ids) && issubset(keys(ROWS), ids)
    count_of(b) = count(r -> r.basis == b, values(ROWS))
    println("$BENCH: $(length(ids) - length(ROWS)) rows with a formula, $(count_of("proved")) proved, $(count_of("FriCAS")) FriCAS, $(count_of("open")) open")
    for p in PROBLEMS
        row = get(ROWS, nonelementary_row(p.name), nothing)
        row === nothing && continue
        st = nonelementary_status(ROWS, p, Statement("says so"), "X")[1]
        @test st == (row.basis == "open" ? :unverified : :verified_nonelementary)
        # no row of the table has an elementary formula from the source
        f, _, params = p.args(nothing)
        names = Symbol[:x; sort!(collect(keys(params)); by = string)]
        @test !(elementary_text(p.known) && is_antiderivative(make_evaluator(p.known, names), make_evaluator(f, names), params))
        row.basis == "FriCAS" && @test elementary_text(f)
    end
end

if BENCH == "F_integration"
    # the conditions under which docs/nonelementary.md proves the rows, at both sets of parameter values
    notwhole(v...) = all(!isinteger, v)
    const CONDITIONS = Dict(
        166 => p -> p.f != 1, 179 => p -> p.a * p.d != p.b * p.c,
        180 => p -> p.a * p.d != p.b * p.c && p.a * p.g != p.b * p.f && p.c * p.g != p.d * p.f,
        187 => p -> notwhole(p.p, p.q) && p.h != p.i * p.e / p.f, 189 => p -> p.b * p.d != p.a * p.e, 190 => p -> p.d * p.g != p.e * p.f,
        209 => p -> notwhole(p.m), 215 => p -> p.a^2 != p.b^2, 219 => p -> 2p.c * p.d != p.b * p.e, 355 => p -> notwhole(p.m, p.n),
        357 => p -> notwhole(p.m), 408 => p -> notwhole(p.m), 458 => p -> notwhole(p.n), 465 => p -> p.c^2 * p.d + p.e != 0,
        519 => p -> p.a^2 != p.b^2, 529 => p -> p.a^2 != p.b^2, 612 => p -> p.b^2 + p.d != 0, 610 => p -> p.d != p.b^2,
        617 => p -> p.a * p.d != p.b * p.c && notwhole(p.n), 621 => p -> notwhole(p.m))
    @testset "the proofs hold at the values of the benchmark" begin
        for p in PROBLEMS
            id = parse(Int, nonelementary_row(p.name))
            haskey(ROWS, string(id)) || continue
            for vals in (p.args(nothing)[3], p.params2)
                used = [k for k in keys(vals) if uses_parameter(k, p.args(nothing)[1])]
                @test all(k -> !iszero(vals[k]), used)
                @test get(CONDITIONS, id, _ -> true)(NamedTuple(k => v for (k, v) in vals))
            end
        end
    end
    @testset "every row without a source formula is in the table or has a formula from elsewhere" begin
        none = [nonelementary_row(p.name) for p in PROBLEMS if p.accept_unsolved]
        # closed forms in hyper (479, 561) and in polylog (510)
        @test setdiff(none, keys(ROWS)) == ["479", "510", "561"] && issubset(keys(ROWS), none)
    end
end
