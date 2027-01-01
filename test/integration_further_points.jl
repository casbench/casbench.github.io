# An integrand that is not real at four of the six check points in (0, 1) (sqrt(x - 2) at none of them) is checked at
# further points, real ones beyond 1 and complex ones. Until 2026-12-31 every answer to such a case was `unverified`,
# whatever the system: 105 of the 639 cases of bench F and 36 of the 641 of bench H for Bela 0.1.5. No system is started.
#
#   julia --project=envs/subprocess test/integration_further_points.jl
using Test
include(joinpath(@__DIR__, "..", "lib", "common.jl"))
using .BenchCommon
include(joinpath(@__DIR__, "..", "lib", "integration_check.jl"))

struct ValueAnswer
    F::Function
end
Base.string(::ValueAnswer) = "answer"
EVAL(a::ValueAnswer, pt) = a.F(pt)
answer(F) = ValueAnswer(pt -> F(ComplexF64(pt[:x])))
verdict(F, f) = check_integral(answer(F), f, "")

@testset "further check points" begin
    # never real on (0, 1)
    st, note = verdict(x -> 2 / 3 * (x - 2)^1.5, "sqrt(x-2)")
    @test st == :verified_numeric && occursin("further points used", note)
    st, note = verdict(x -> 2 / 3 * (x - 2)^1.5 + x / 10, "sqrt(x-2)")
    @test st == :unverified && occursin("mismatch at the further point", note)
    @test verdict(x -> 0.0, "sqrt(x-2)")[1] == :unverified
    # real beyond 1 only, and an answer for the real axis only: no credit away from it, and not wrong either
    @test verdict(x -> 2 / 3 * real(x - 2)^1.5, "sqrt(x-2)")[1] == :unverified
    # on a cut of the integrand for every real x
    @test verdict(x -> im * x^2 / 2 * sign(real(x)), "sqrt(-x^2)")[1] == :unverified
    @test verdict(x -> imag(x) > 0 ? -im * x^2 / 2 : im * x^2 / 2, "sqrt(-x^2)")[1] == :verified_numeric
    # one that can't be evaluated is not verified, nor is a vanishing integrand
    @test check_integral(ValueAnswer(pt -> nothing), "sqrt(x-2)", "")[1] == :unverified
    @test verdict(x -> 0.0, "sqrt(x-2)/10^9")[1] == :unverified
    # a small integrand is no obstacle to a right answer (bench F case 47)
    @test verdict(x -> 2 / 3 * (x - 2)^1.5 / 10^4, "sqrt(x-2)/10^4")[1] == :verified_numeric
    @test verdict(x -> 2 / 3 * (x - 2)^1.5 / 10^4 * 1.05, "sqrt(x-2)/10^4")[1] == :unverified
    # with four usable points in (0, 1) the check is as before, a wrong answer included
    @test !occursin("further", verdict(x -> x^3 / 3, "x^2")[2])
    @test verdict(x -> x, "x^2")[1] == :wrong
end

@testset "an answer without a value at some points" begin
    # x^(a+1)/(a+1) has no value at a = -1, where EVAL raises: right at the first set, not usable at the second
    F(pt) = pt[:a] == -1 ? error("cannot convert this Python 'Infinity' to a Julia 'Float64'") : pt[:x]^(pt[:a] + 1) / (pt[:a] + 1)
    first_set, second_set = merge(FPARAMS, Dict(:a => 2.0)), merge(FPARAMS, Dict(:a => -1.0))
    st, note = check_two_sets(ValueAnswer(F), "x^a", ""; params = first_set, params2 = second_set)
    @test st == :verified_numeric && occursin("not usable", note)
    @test check_integral(ValueAnswer(F), "x^a", ""; params = second_set)[1] == :unverified
    # a wrong finite value at the second set is still wrong
    G(pt) = pt[:a] == -1 ? 2 * log(pt[:x]) : F(pt)
    @test check_two_sets(ValueAnswer(G), "x^a", ""; params = first_set, params2 = second_set)[1] == :wrong
end

@testset "points for the adapters that evaluate inside their system" begin
    @test check_xs("x^2", FPARAMS) == FPOINTS
    @test check_xs("sqrt(x-2)", FPARAMS) == (FPOINTS..., FEXTRA...)
    SECOND_PARAMS[] = merge(FPARAMS, Dict(:a => -2.0))
    @test check_xs("sqrt(x+a)", FPARAMS) == (FPOINTS..., FEXTRA...)      # real at the first set only
    pts = integration_points(FPARAMS, check_xs("sqrt(x+a)", FPARAMS), false, FCOMPLEX_POINT)
    @test length(pts) == 2 * 3 * length((FPOINTS..., FEXTRA...))
    SECOND_PARAMS[] = nothing
end
