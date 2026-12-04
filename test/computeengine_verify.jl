using Test
include(joinpath(@__DIR__, "..", "lib", "common.jl"))
using .BenchCommon
include(joinpath(@__DIR__, "..", "lib", "adapters", "computeengine.jl"))
include(joinpath(@__DIR__, "..", "lib", "integration_check.jl"))
@testset "Compute Engine: an integral left unevaluated, whole or residual, is unsolved" begin
    answer(text) = CEAnswer(text, Dict{ComplexF64,ComplexF64}(), nothing, Float64[], NaN, UInt64(0))
    @test UNSOLVED(:integrate_text, answer(raw"\int\frac{1}{\log(x)}\,\mathrm{d}x"))
    @test UNSOLVED(:integrate_text, answer(raw"\frac{x^{2}}{2}+\mathrm{Integral}(\tanh(c+dx^{n})x^{m-n}, x)"))
    @test !UNSOLVED(:integrate_text, answer(raw"\mathrm{SinIntegral}(x)"))
end
@testset "Compute Engine integral self-check" begin
    cmd = VERIFY_INTEGRAL_COMMAND(raw"\frac{x^3}{3}", "x^2", "x")
    @test occursin("verify_integral", cmd)
    @test VERIFY_INTEGRAL(raw"\frac{x^3}{3}", "x^2", "x") == "0"
    answer, first_time, warm_time = time_call(() -> INTEGRATE_TEXT("x^2", "x", FPARAMS); repeats=1, answer_boundary=true)
    @test isfinite(first_time) && isfinite(warm_time)
    status, note = check_integral(answer, "x^2", ""; certified="x^3/3", complex_point=FCOMPLEX_POINT)
    @test status == :verified_numeric
    @test occursin("complex x=", note)
    @test occursin("certified: agree", note)
end
@testset "Compute Engine: e and i are parameters, Rubi rules loaded" begin
    # e and i take their FPARAMS values, not Euler's number and the imaginary unit
    for integrand in ("1/(e+f*x)", "i*x")
        status, note = check_integral(INTEGRATE_TEXT(integrand, "x", FPARAMS), integrand, "")
        @test status == :verified_numeric
    end
    # solved by the Rubi rules, not by the built-in antiderivative
    answer = INTEGRATE_TEXT("cos(sqrt(x))", "x", FPARAMS)
    @test !UNSOLVED(:integrate_text, answer)
    status, note = check_integral(answer, "cos(sqrt(x))", "")
    @test status == :verified_numeric
end
