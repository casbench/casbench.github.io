# Bench H: an answer without a value at a negative integer exponent is checked at a half-integer one, and only then
# (H_osr/problems.jl, general_values; lib/integration_check.jl, check_general_set). No system is started.
#   julia --project=envs/subprocess test/general_params_h.jl
using Test
include(joinpath(@__DIR__, "..", "lib", "common.jl"))
using .BenchCommon
include(joinpath(@__DIR__, "..", "lib", "integration_check.jl"))
include(joinpath(@__DIR__, "..", "H_osr", "problems.jl"))
struct GeneralAnswer
    F::Function
end
Base.string(::GeneralAnswer) = "answer"
EVAL(a::GeneralAnswer, pt) = a.F(pt[:x], pt[:m])
first_set = merge(FPARAMS, Dict(:m => -2.0))
half = merge(first_set, Dict(:m => -1.5))
function verdict(F; general = half)
    a = GeneralAnswer(F)
    r = check_two_sets(a, "x^m", ""; params = first_set)
    check_general_set(r, a, "x^m", ""; params = first_set, params3 = general)
end
@testset "an exponent at which the answer has no value" begin
    gap(x, m) = m == -2 ? NaN : x^(m + 1) / (m + 1)
    st, note = verdict(gap)
    @test st == :verified_numeric && occursin("checked with m=-1.5", note)
    @test verdict(gap; general = nothing)[1] == :unverified
    @test verdict((x, m) -> m == -2 ? NaN : x^(m + 1))[1] == :wrong                 # wrong at the other exponent
    @test verdict((x, m) -> NaN)[1] == :unverified
    @test verdict((x, m) -> m == -2 ? x : x^(m + 1) / (m + 1))[1] == :wrong         # a wrong value at m = -2 counts
    @test verdict((x, m) -> m == -2 && x > 0.3 ? NaN : x^(m + 1) / (m + 1))[1] == :unverified   # some values: as before
    @test !occursin("no value", verdict((x, m) -> x^(m + 1) / (m + 1))[2])
end
@testset "the moved exponents satisfy the rules" begin
    with3 = [p for p in PROBLEMS if p.params3 !== nothing]
    @test !isempty(with3)
    for p in with3
        r = only(r for r in RULES if r.id == first(split(p.name, ' ')))
        @test satisfies(r.conditions, Dict{Symbol,Float64}(p.params3), r.variables)
        @test all(k -> sign(p.params3[k]) == sign(p.args(nothing)[3][k]), keys(p.params3))
    end
    println("bench H: $(length(with3)) of $(length(PROBLEMS)) rules with a general set")
end
