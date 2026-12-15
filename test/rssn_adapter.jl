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
    @test !UNSOLVED(:integrate_text, INTEGRATE_TEXT("sqrt(x^3+1)/x", "x"))
    @test UNSOLVED(:integrate_text, INTEGRATE_TEXT("1/log(sin(x))", "x"))      # returned as integral(...)
    @test !UNSOLVED(:integrate_text, INTEGRATE_TEXT("x^2", "x"))
    @test INTEGRATE_TEXT("1/(e+f*x)", "x").text == "ln(f*x + e)/f"              # e is a parameter, not Euler's number
    @test isapprox(EVAL(OPS[:gcd]((x^2 - 1)*(x + 2), (x + 1)*(x + 2)^2), Dict(:x => 2.5)), 15.75)
    @test OPS[:cfactor](x^2 + 1).text == "(x + I)*(x - I)"
    @test OPS[:assume_simplify](sqrt(x^2), x).text == "x"
    @test OPS[:desolve_ivp]("y'", yy -> -2 * yy, "y", VAR[:t], 1).text == "exp(-2*t)"
    @test isapprox(EVAL(OPS[:subs_text]("x^2 + a*x + 1", ["a" => "2*sin(b)"]), Dict(:x => 1.5, :b => 0.7)), 1.5^2 + 2*sin(0.7)*1.5 + 1)
    cg = OPS[:codegen_text]("x^2 + y", ["x", "y"], [[2.0, 3.0], [3.0, 4.0]])
    @test cg.values ≈ [7.0, 13.0]
end
