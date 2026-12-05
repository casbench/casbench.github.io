# The second set of parameter values of benches F and H (feedback of Arno Gourdol, 2026-12-04): an answer right on
# one side of a relation between parameters only (a > b, not a < b) passes a check at one set and fails at the other.
#
#   julia --project=envs/subprocess test/second_params.jl
using Test
include(joinpath(@__DIR__, "..", "lib", "common.jl"))
using .BenchCommon
include(joinpath(@__DIR__, "..", "lib", "integration_check.jl"))

@testset "the second set reverses every relation and keeps every sign" begin
    p2 = reversed_params(FPARAMS)
    @test keys(p2) == keys(FPARAMS) && sort(collect(values(p2))) == sort(collect(values(FPARAMS)))
    for (k, v) in FPARAMS, (l, w) in FPARAMS
        v > w && @test p2[k] <= p2[l]                          # a > b becomes a <= b (equal values stay equal)
    end
    @test FPARAMS[:a] > FPARAMS[:b] && FPARAMS2[:a] < FPARAMS2[:b]
    q = reversed_params(Dict(:m => -2.0, :p => -3.0, :a => 2.0, :b => 3.0))
    @test q == Dict(:m => -3.0, :p => -2.0, :a => 3.0, :b => 2.0)   # negative values among themselves
end

@testset "values are kept per set, never read across sets" begin
    v = Dict{Any,ComplexF64}(point_key(0.5, FPARAMS) => 1.0, point_key(0.5, FPARAMS2) => 2.0)
    @test point_value(v, merge(Dict{Symbol,Any}(FPARAMS), Dict(:x => 0.5))) == 1.0
    @test point_value(v, merge(Dict{Symbol,Any}(FPARAMS2), Dict(:x => 0.5))) == 2.0
    w = Dict{Any,ComplexF64}(point_key(0.5, FPARAMS) => 1.0)
    @test point_value(w, merge(Dict{Symbol,Any}(FPARAMS2), Dict(:x => 0.5))) === nothing
    @test point_value(Dict{Any,ComplexF64}(ComplexF64(1.1) => 3.0), Dict(:x => 1.1, :y => 0.7)) == 3.0   # bench I
    SECOND_PARAMS[] = nothing
    @test length(integration_points(FPARAMS, (0.2, 0.4), false, 0.5 + 0.1im)) == 6
    SECOND_PARAMS[] = FPARAMS2
    pts = integration_points(FPARAMS, (0.2, 0.4), true, 0.5 + 0.1im)
    @test length(pts) == 6 + 4 + 6 && count(p -> p[2] === FPARAMS2, pts) == 6
    SECOND_PARAMS[] = nothing
end

# an answer given as a Julia function of the point, for the check
struct Mock
    f::Function
    asked::Bool
end
EVAL(ex::Mock, vals) = ex.f(vals)

@testset "an answer right for a > b only" begin
    integrand = "sqrt((a-b)^2)"                                  # |a - b|
    right_for_a_gt_b = Mock(v -> (v[:a] - v[:b]) * v[:x], false) # (a - b) x
    s1 = check_integral(right_for_a_gt_b, integrand, ""; params = FPARAMS)
    @test s1[1] == :verified_numeric                             # the first set (a > b) cannot see it
    s = check_two_sets(right_for_a_gt_b, integrand, ""; params = FPARAMS, params2 = FPARAMS2)
    @test s[1] == :wrong && occursin(r"^second parameter set \(a=[0-9.]+ b=[0-9.]+\): derivative mismatch", s[2])
    right = Mock(v -> abs(v[:a] - v[:b]) * v[:x], false)
    s = check_two_sets(right, integrand, ""; params = FPARAMS, params2 = FPARAMS2)
    @test s[1] == :verified_numeric && occursin(r"second set \(a=[0-9.]+ b=[0-9.]+\) verified", s[2])
    asked = Mock(v -> (v[:a] - v[:b]) * v[:x], true)            # Maxima asked: its answer is conditioned on set 1
    s = check_two_sets(asked, integrand, ""; params = FPARAMS, params2 = FPARAMS2)
    @test s[1] == :verified_numeric && occursin("second set not applied", s[2])
    @test check_two_sets(right, "x^2", ""; params = FPARAMS, params2 = FPARAMS2) ==
          check_integral(right, "x^2", ""; params = FPARAMS)     # no parameter: nothing more to check
end

@testset "bench F and H problems carry their second set" begin
    include(joinpath(@__DIR__, "..", "F_integration", "problems.jl"))
    @test all(p -> p.params2 === FPARAMS2, PROBLEMS)
end
