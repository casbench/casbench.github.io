# Bela is driven by SymPy's adapter (lib/adapters/bela.jl) and SymPy by the same file without Bela's additions: each
# must be the system it is named after, and only Bela has the Z-transform.
#
#   julia --project=envs/sympy test/bela_adapter.jl sympy|bela
using Test
include(joinpath(@__DIR__, "..", "lib", "common.jl"))
using .BenchCommon
system = only(ARGS)
system in ("sympy", "bela") || error("unknown adapter")
include(joinpath(@__DIR__, "..", "lib", "adapters", system * ".jl"))
include(joinpath(@__DIR__, "..", "D_coverage", "problems.jl"))

@testset "$system is itself" begin
    is_bela = system == "bela"
    @test SYSTEM == (is_bela ? "Bela" : "SymPy")
    @test first(first(VERSIONS())) == SYSTEM
    @test occursin("sympy_bela", PyC.pyconvert(String, PyC.pyimport("sympy").__file__)) == is_bela
    @test (OPS[:ztrans] === missing) == !is_bela
    if is_bela
        case = only(filter(p -> p.op == :ztrans, PROBLEMS))
        @test case.check(OPS[:ztrans](case.args(VAR)...)) == :verified
        @test case.check(OPS[:ztrans](case.args(VAR)...) + 1) == :wrong
    end
end
