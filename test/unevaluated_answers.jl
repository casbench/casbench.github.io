# Integrals returned unevaluated are unsolved (feedback of Arno Gourdol, 2026-12-04):
# - check_integral, for a reference with no closed form, did not see the LaTeX \int of Compute Engine (45 bench F
#   cases "returned, not checked"), and took special functions (SinIntegral, sin_integral, log_integral) for one;
# - the provisional record of an integration case said "unverified" for an answer returned unevaluated, which an
#   interrupted warm timing then kept (42 bench H cases of Compute Engine).
#
#   julia test/unevaluated_answers.jl
using Test
include(joinpath(@__DIR__, "..", "lib", "common.jl"))
using .BenchCommon
include(joinpath(@__DIR__, "..", "lib", "integration_check.jl"))

@testset "unevaluated integrals, in every notation" begin
    for s in (raw"\int x^2\,\mathrm{d}x", raw"\int\frac{1}{x}\mathrm{d}x", "integrate(f(x), x)", "'integrate(f(x),x)",
              "Integral(f(x), x)", "integral(f(x), x)", "x + Integrate[f[x], x]", "∫ f(x) dx",
              raw"\frac{x^{2}}{2}+\mathrm{Integral}(\tanh(x), x)")             # a residual integral of a partial answer
        @test unevaluated(s)
    end
    for s in (raw"\mathrm{SinIntegral}(x)", raw"\mathrm{CosIntegral}(x)", "sin_integral(x)", "log_integral(x)",
              "exp_integral_e(1, x)", "SinIntegral[x]", "Si(x) + Ci(x)", raw"\sin(x)+\intercal")
        @test !unevaluated(s)
    end
    @test check_integral(raw"\int\frac{\sin(x)}{\log(x)}\,\mathrm{d}x", "sin(x)/log(x)", "Unintegrable")[1] == :unsolved
end

# A closed form for an integral to which the source gives none is checked like any other (until 2027-01-01 it was
# unverified, not checked); what has an integral left in it is none.
struct ClosedForm
    F::Function
    text::String
end
Base.string(a::ClosedForm) = a.text
EVAL(a::ClosedForm, pt) = a.F(pt[:x])
@testset "a closed form where the source has none" begin
    f = "sin(x)/x"
    si(x) = sum((-1)^k * x^(2k + 1) / ((2k + 1) * factorial(2k + 1)) for k in 0:8)
    for reference in ("Unintegrable[Sin[x]/x, x]", "CannotIntegrate(sin(x)/x,x)", "x*Unintegrable(sin(x)/x,x)+1")
        st, note = check_integral(ClosedForm(si, "sin_integral(x)"), f, reference)
        @test st == :verified_numeric && occursin("reference has no closed form; leaves=", note) && !occursin("grade", note)
        @test check_integral(ClosedForm(sin, "sin(x)"), f, reference)[1] == :wrong
        @test check_integral(ClosedForm(x -> 0.0, "0"), f, reference)[1] == :wrong
        @test check_integral(ClosedForm(x -> nothing, "an error text"), f, reference)[1] == :unverified
        # a partial answer, even if its system can evaluate the integral in it
        @test check_integral(ClosedForm(si, "x-integrate(1-sin(x)/x,x)"), f, reference)[1] == :unsolved
    end
end

@testset "a provisional record of an unevaluated answer is unsolved" begin
    r = pending_record("H_osr", "Compute Engine", 51, "case", "integrate_text", raw"\int f\,\mathrm{d}x", 0.5, NaN,
                       "input", 1.0, "run"; unsolved = true)
    @test (r.status, r.note) == ("unsolved", "returned unevaluated; warm timing interrupted")
    r = pending_record("H_osr", "Compute Engine", 51, "case", "integrate_text", "x^2/2", 0.5, NaN, "input", 1.0, "run";
                       unsolved = false)
    @test (r.status, r.note) == ("unverified", "warm timing or numeric verification interrupted")
    # the worker decides with the adapter's UNSOLVED, the same test as the final status
    worker = read(joinpath(@__DIR__, "..", "lib", "worker.jl"), String)
    @test occursin("unsolved = declined_answer(answer)", worker)
    @test occursin(r"elseif declined_answer\(out\)\s+:unsolved", worker)
end

# A system that declines by an exception has not solved the problem; it has not crashed either (issue 8: SymJIntegrate's
# own time limit for a method, shorter than the case budget, and no method finding an antiderivative were errors)
@testset "declining exceptions are unsolved" begin
    for msg in ("TimedOut: no answer within the time limit of 10.0 s",
                "ArgumentError: integrate: no antiderivative found for sin(x)^x in x",
                "ArgumentError: integrate: the pieces of piecewise(...) change at infinitely many points, and an antiderivative for all of them was not found",
                "NotElementary: no elementary antiderivative", "RischNotImplemented: radical of a non-rational expression")
        @test declined_error(msg)
    end
    for msg in ("MethodError: no method matching Sym(::Expr)", "DomainError with -1.0:", "BoundsError: attempt to access")
        @test !declined_error(msg)
    end
    worker = read(joinpath(@__DIR__, "..", "lib", "worker.jl"), String)
    @test occursin("declined = declined_error(msg)", worker)
end
