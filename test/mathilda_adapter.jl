# The mathilda adapter (lib/adapters/mathilda.jl): the Maple-like text in Mathematica syntax, the numbers mathilda
# prints, and a few operations against the pinned binary (MATHILDA, from flake.nix).
#
#   julia --project=envs/subprocess test/mathilda_adapter.jl
using Test
include(joinpath(@__DIR__, "..", "lib", "common.jl"))
using .BenchCommon
include(joinpath(@__DIR__, "..", "lib", "integration_check.jl"))
include(joinpath(@__DIR__, "..", "lib", "adapters", "mathilda.jl"))

@testset "translation to Mathematica syntax" begin
    @test mtext("arctan(x)/sqrt(3)") == "(ArcTan[x]/Sqrt[3])"
    @test mtext("exp(-x^2)*ln(x)") == "(Exp[(-(x)^(2))]*Log[x])"
    @test mtext("C*x+D") == "((pC*x) + pD)"                  # C, D, E, I, N are built-in symbols of the language
    @test mtext("Pi*I") == "(Pi*I)"
    @test mtext("EllipticF(x, 1/2)") == "EllipticF[ArcSin[x], ((1/2))^2]"   # amplitude and parameter m = k^2
    @test_throws ErrorException mtext("AppellF1(1, 2, 3, 4, 5, x)")
    @test mnum(1.0e-5) == "(1.0*^-5)"
end

@testset "numbers printed by mathilda" begin
    @test parse_number("0.4054651081081644 + 3.141592653589793*I") == ComplexF64(0.4054651081081644, 3.141592653589793)
    @test parse_number("-1.5*I") == ComplexF64(0, -1.5)
    @test parse_number("1.2*^-7") == ComplexF64(1.2e-7)
    @test parse_number("Indeterminate") === nothing
end

@testset "operations against the binary" begin
    a = INTEGRATE_TEXT("1/(x^3+1)", "x", FPARAMS)
    @test check_two_sets(a, "1/(x^3+1)", ""; params = FPARAMS, params2 = FPARAMS2)[1] == :verified_numeric
    b = INTEGRATE_TEXT("1/(a+b*cos(x))", "x", FPARAMS)
    @test check_two_sets(b, "1/(a+b*cos(x))", ""; params = FPARAMS, params2 = FPARAMS2)[1] in (:verified_numeric, :wrong, :unverified)
    @test UNSOLVED(:integrate_text, MAnswer("Integrate[Sqrt[x^3 + 1]*Log[x], x]"))
    @test !UNSOLVED(:integrate_text, MAnswer("SinIntegral[x]"))
    @test length(OPS[:factor](VAR[:x]^4 - 1)[2]) == 3
    @test isapprox(EVAL(OPS[:limit]((1 + 1 / VAR[:x])^VAR[:x], VAR[:x], Inf), Dict{Symbol,Float64}()), exp(1))
end
