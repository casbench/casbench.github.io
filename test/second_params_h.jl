# Bench H: the second set of each rule satisfies the rule's conditions (H_osr/problems.jl, second_values).
#   julia --project=envs/subprocess test/second_params_h.jl
using Test
include(joinpath(@__DIR__, "..", "lib", "common.jl"))
using .BenchCommon
include(joinpath(@__DIR__, "..", "lib", "integration_check.jl"))
include(joinpath(@__DIR__, "..", "H_osr", "problems.jl"))
byid = Dict(r.id => r for r in RULES)
@testset "bench H second sets" begin
    with2 = [p for p in PROBLEMS if p.params2 !== nothing]
    @test length(with2) > length(PROBLEMS) ÷ 2
    for p in with2
        r = byid[first(split(p.name, ' '))]
        @test satisfies(r.conditions, Dict{Symbol,Float64}(p.params2), r.variables)
        @test all(k -> sign(p.params2[k]) == sign(p.args(nothing)[3][k]), keys(p.params2))   # signs kept
    end
    println("bench H: $(length(with2)) of $(length(PROBLEMS)) rules with a second set")
end
