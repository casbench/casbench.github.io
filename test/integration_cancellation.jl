# A right answer whose large terms cancel has no correct digit left in Float64 (bench F case 625, x^100*GAMMA(3,a*x): the
# terms of its antiderivative are near 1e140, its derivative is 1e-68 to 1e-8). Until 2027-01-01 the check called such an answer
# wrong, or verified it where both the integrand and the computed derivative were below the tolerance, which
# the answer 0 passed as well. No system is started.
#
#   julia --project=envs/subprocess test/integration_cancellation.jl
using Test
include(joinpath(@__DIR__, "..", "lib", "common.jl"))
using .BenchCommon
include(joinpath(@__DIR__, "..", "lib", "integration_check.jl"))

struct RealAnswer
    F::Function
    digits::Bool                             # whether its system can compute the quotient with more digits
end
Base.string(::RealAnswer) = "answer"
EVAL(a::RealAnswer, pt) = a.F(pt[:x])
EVAL_DERIVATIVE(a::RealAnswer, pt, h) = a.digits ?
    setprecision(() -> (a.F(big(pt[:x]) + big(h)) - a.F(big(pt[:x]) - big(h))) / (2big(h)), 1024) : nothing
verdict(F, f; digits = false) = check_integral(RealAnswer(F, digits), f, "")

# x^40 exp(-x): the sum with 40! in it, written out
poly(x) = sum(factorial(big(40)) / factorial(big(k)) * oftype(x, 1) * x^k for k in 0:40)
long(x) = x isa BigFloat ? -exp(-x) * poly(x) : Float64(-exp(-x) * sum(Float64(factorial(big(40)) / factorial(big(k))) * x^k for k in 0:40))
const F40 = "x^40*exp(-x)"

@testset "cancellation is not a wrong answer" begin
    st, note = verdict(long, F40)
    @test st == :unverified && occursin("large terms cancel", note)
    st, note = verdict(long, F40; digits = true)
    @test st == :verified_numeric && occursin("more digits", note)
    # wrong answers of the same form: unverified, or wrong where the error is large enough to see, and wrong with more
    # digits
    @test verdict(x -> 2long(x), F40)[1] == :unverified
    for bad in (x -> 2long(x), x -> long(x) * (1 + x / 30), x -> long(x) + x^30)
        @test verdict(bad, F40)[1] in (:unverified, :wrong)
        @test verdict(bad, F40; digits = true)[1] == :wrong
    end
end

@testset "next to a pole" begin
    # the quotient with the step of Float64 is off by 0.08 % at 0.57, however many digits it has
    f = "-1/(x-0.5708)^5"
    @test verdict(x -> 1 / (4 * (x - oftype(x, 0.5708))^4), f; digits = true)[1] == :verified_numeric
    @test verdict(x -> 1.001 / (4 * (x - oftype(x, 0.5708))^4), f; digits = true)[1] == :wrong
end

@testset "a plain wrong answer stays wrong" begin
    @test verdict(x -> x^3, "x^2")[1] == :wrong
    @test verdict(x -> x^3 / 3 + 1e-3x, "x^2")[1] == :wrong
    @test verdict(x -> x^3 / 3 + 1000.0, "x^2")[1] == :verified_numeric
    @test verdict(x -> exp(20x), "20*exp(20*x)+1")[1] == :wrong        # large and curved, but resolved
    @test verdict(x -> exp(20x), "20*exp(20*x)")[1] == :verified_numeric
    # right at most points, wrong from one on
    @test verdict(x -> x < 0.6 ? x^3 / 3 : x^3, "x^2")[1] in (:wrong, :unverified)
end

@testset "a small integrand needs a derivative of its size" begin
    st, note = verdict(x -> 0.0, "x^2/10^6")
    @test st == :unverified && occursin("too small for the tolerance", note)
    @test verdict(x -> x^3 / 3 / 10^6 * 1.05, "x^2/10^6")[1] == :unverified
    @test verdict(x -> x^3 / 3 / 10^6, "x^2/10^6")[1] == :verified_numeric
    @test verdict(x -> zero(x), "x^2/10^6"; digits = true)[1] == :unverified   # the small integrand itself has an error
    # a quickly decaying integrand: three points are large enough, and a fourth is within the tolerance
    decay = "exp(-40*x)"
    @test verdict(x -> -exp(-40x) / 40, decay)[1] == :verified_numeric
    @test verdict(x -> -round(exp(-40x) / 40; digits = 15), decay)[1] == :verified_numeric
    @test verdict(x -> -round(exp(-40x) / 40; digits = 12), decay)[1] == :unverified
end
