# An antiderivative in polylogarithms is an answer: the integrand has no elementary one. The SymPy adapter took every
# result whose text contains polylog( for one returned unevaluated, so that such an integral was recorded unsolved
# without a check (bench H case 70 of the run 20261206_host2_full_faa387a). An unevaluated integral stays unsolved.
#
#   julia --project=envs/sympy test/sympy_polylog.jl [sympy|bela]
using Test
include(joinpath(@__DIR__, "..", "lib", "common.jl"))
using .BenchCommon
system = isempty(ARGS) ? "sympy" : only(ARGS)
system in ("sympy", "bela") || error("unknown adapter")
include(joinpath(@__DIR__, "..", "lib", "adapters", system * ".jl"))
include(joinpath(@__DIR__, "..", "lib", "integration_check.jl"))

@testset "antiderivatives in polylogarithms" begin
    for (integrand, op) in (("log(1-x)/x", :integrate_text), ("polylog(2,x)/x", :integrate_text))
        out = INTEGRATE_TEXT(integrand, "x")
        @test occursin("polylog(", string(out))
        @test !UNSOLVED(op, out)
        @test check_integral(out, integrand, "")[1] == :verified_numeric
        @test check_integral(out + x / 10, integrand, "")[1] == :wrong
    end
    @test UNSOLVED(:integrate_text, INTEGRATE_TEXT("polylog(2,x)*exp(sin(x))", "x"))       # Integral(...)
    @test UNSOLVED(:simplify, S.polylog(2, x))                                              # other operations: as before
end
