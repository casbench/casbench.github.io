# The integrand of benches F and H is built for Symbolics.jl and SymJ.jl by evaluating its Julia translation. Until
# 2026-11-28 that evaluation ran in Main, where the special functions of the translation (expint, expinti, sinint,
# cosint, sinhint, coshint, gamma with two arguments, zeta) are not defined: the case was an UndefVarError of the
# adapter, and the system never received it (20 F cases for Symbolics.jl, 24 for SymJ.jl). The evaluation now sees
# SpecialFunctions (and RischIntegrate's Shi and Chi); what a system cannot integrate is its own answer or error.
#
#   julia --project=envs/symbolics test/integrand_scope.jl symbolics
#   julia --project=envs/symj test/integrand_scope.jl symj
using Test
include(joinpath(@__DIR__, "..", "lib", "common.jl"))
using .BenchCommon
system = only(ARGS)
system in ("symbolics", "symj") || error("unknown adapter")
include(joinpath(@__DIR__, "..", "lib", "adapters", system * ".jl"))
@testset "special functions reach $system" begin
    for integrand in ("Ei(x)/x", "Si(x)", "x*Ci(x)", "Shi(x)", "Chi(x)/x", "GAMMA(2,x)", "erf(x)")
        out = try INTEGRATE_TEXT(integrand, "x") catch err; err end
        @test !(out isa UndefVarError)
    end
end
# SymJ exports lambertw, which the evaluation in Main saw; the scope must keep it (cases 634 to 636 of the rerun of
# 2026-11-28 were an UndefVarError of the adapter)
system == "symj" && @testset "SymJ's own functions reach symj" begin
    out = try INTEGRATE_TEXT("LambertW(x)", "x") catch err; err end
    @test !(out isa UndefVarError)
    # the Fresnel integrals (SymJ's fresnelc, fresnels) and the polylogarithm (PolyLog.jl's li, which SymJ extends):
    # bench F cases 613 to 615 and 631 to 633 were an UndefVarError of the adapter (issue 8)
    for integrand in ("FresnelC(x)", "x*FresnelS(x)", "polylog(2,x)/x", "x*polylog(3,x)")
        out = try INTEGRATE_TEXT(integrand, "x") catch err; err end
        @test !(out isa UndefVarError)
    end
end
