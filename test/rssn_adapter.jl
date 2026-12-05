# The RSSN adapter (lib/adapters/rssn.jl) against the real library: the expressions of the problem files, the answers
# the checks read, and the numeric evaluation of an answer at a real point (by RSSN) and at a complex one (in Julia).
#
#   julia --project=envs/rssn test/rssn_adapter.jl
using Test
include(joinpath(@__DIR__, "..", "lib", "common.jl"))
using .BenchCommon
include(joinpath(@__DIR__, "..", "lib", "adapters", "rssn.jl"))
x, y = VAR[:x], VAR[:y]
@testset "RSSN adapter" begin
    @test OPS[:integrate](x * exp(x), x).text == "(x - 1)*exp(x)"
    unit, fs = OPS[:factor](x^4 - 1)
    @test length(fs) == 3 && all(m == 1 for (_, m) in fs)
    @test [s.text for s in OPS[:solve](cos(x), 1 // 2, x)] == ["1/3*pi"]
    @test OPS[:ifactor](big(221)) == [13 => 1, 17 => 1]
    @test isapprox(EVAL(OPS[:limit]((1 + 1 / x)^x, x, Inf), Dict{Symbol,Float64}()), exp(1))   # E is Euler's number
    @test isapprox(EVAL(INTEGRATE_TEXT("sin(x)/x", "x"), Dict(:x => 0.5)), 0.49310741804306674)   # si, by RSSN
    @test isapprox(EVAL(OPS[:integrate](x^2, x), Dict(:x => 0.5 + 0.25im)), (0.5 + 0.25im)^3 / 3)  # complex, in Julia
    @test UNSOLVED(:integrate_text, INTEGRATE_TEXT("sqrt(x^3+1)/x", "x"))      # returned as integral(...)
    @test !UNSOLVED(:integrate_text, INTEGRATE_TEXT("x^2", "x"))
    @test INTEGRATE_TEXT("1/(e+f*x)", "x").text == "ln(f*x + e)/f"              # e is a parameter, not Euler's number
end
