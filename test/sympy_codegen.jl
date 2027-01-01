# Bench I cases 13 and 14 for SymPy (a tree compiled by lambdify, then a thousand calls) were errors of the adapter:
# lambdify looks at the Python frame of its caller, and a call made straight from Julia has none ("'NoneType' object
# has no attribute 'f_locals'"); past that, the function came back wrapped in a Sym, and calling a Sym substitutes for
# its free symbols (SymPyCore), which for a function never ends. No call ever reached the compiled function.
#
#   julia --project=envs/sympy test/sympy_codegen.jl [sympy|bela]
using Test
include(joinpath(@__DIR__, "..", "lib", "common.jl"))
using .BenchCommon
system = isempty(ARGS) ? "sympy" : only(ARGS)
system in ("sympy", "bela") || error("unknown adapter")
include(joinpath(@__DIR__, "..", "lib", "adapters", system * ".jl"))

@testset "lambdify and its calls" begin
    points = [[0.1i, 1.0 + i] for i in 1:5]
    out = CODEGEN_TEXT("sin(x)*y+2", ["x", "y"], points)
    @test out.values isa Vector && all(v -> v isa Float64, out.values)
    @test out.values ≈ [sin(p[1]) * p[2] + 2 for p in points]
    @test isfinite(out.elapsed) && out.elapsed > 0
end
