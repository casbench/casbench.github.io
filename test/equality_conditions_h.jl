# The equations among the conditions of the rules of bench H are put into the integrands (H_osr/equalities.jl): the
# same function at the rule's values, for every rule with such a condition, and a choice of the parameter that no system
# enters. No system is started.
#
#   julia --project=envs/subprocess test/equality_conditions_h.jl           the tests
#   julia --project=envs/subprocess test/equality_conditions_h.jl write     H_osr/equalities.tsv anew
using Test
include(joinpath(@__DIR__, "..", "lib", "common.jl"))
using .BenchCommon
include(joinpath(@__DIR__, "..", "H_osr", "problems.jl"))

const LISTED = joinpath(@__DIR__, "..", "H_osr", "equalities.tsv")
const CHANGED = [r for r in RULES if !isempty(r.eliminated)]
listing() = "id\tparameter\tvalue\tintegrand\n" *
    join("$(r.id)\t$s\t$v\t$(r.integrand)\n" for r in CHANGED for (s, v) in r.eliminated)
ARGS == ["write"] && (write(LISTED, listing()); exit())

source(r) = only(q for q in SOURCE_RULES if q.id == r.id)
problem(r) = only(p for p in PROBLEMS if first(split(p.name, ' ')) == r.id)
polynomial(s) = (e = Meta.parse(s); parameter_polynomial(Expr(:call, :-, e.args[2], e.args[3])))
rule(integrand, result, conditions) =
    (id = "r", variables = [:x, :a, :b, :f, :g, :m, :n, :p], integrand, result, conditions)
chosen(args...) = eliminate_equalities(rule(args...)).eliminated

@testset "solving an equation" begin
    for (eq, s, v) in (("m == (n+((-1.0)*(1.0)))", :m, "n-1"), ("m == (n+((-1.0)*(1.0)))", :n, "m+1"),
                       ("m+n == 0.0", :m, "-n"), ("((b*f)+(((-1.0)*a)*g)) == 0.0", :f, "a*g/b"),
                       ("(((n*(p+((-1.0)*(1.0))))+(1.0)) == (0.0))", :p, "(n-1)/n"), ("2*m == n", :m, "0.5*n"),
                       ("a*b == g+f", :a, "(f+g)/b"), ("a*b+a*g == 1.0", :a, "1/(b+g)"),
                       ("a^2 == b", :a, nothing), ("a == b", :m, nothing))
        @test solve_for(polynomial(eq), s) == v
    end
    @test parameter_polynomial(:(sin(a) + b)) === nothing
end

@testset "which parameter" begin
    @test chosen("a*(x)^(m)*(b)^((x)^(n))", "a", "m == n - 1") == [(:m, "n-1")]       # same size, same count: the alphabet
    @test chosen("a*(x)^(m)", "m", "m == n - 1") == [(:m, "n-1")]                    # one that the integrand has
    @test chosen("a*(x)^(m)", "a", "a == m + 1") == [(:m, "a-1")]                     # an exponent first
    @test chosen("(x)^(m)+(x)^(n)+(x)^(m)", "a", "m == n - 1") == [(:n, "m+1")]       # the shortest integrand
    @test chosen("(x)^(m)+(x)^(n)", "m", "m == n - 1") == [(:n, "m+1")]               # the least in the replacement
    @test chosen("a*(x)^(m)", "a", "m != n") == [] && chosen("a*x", "a", "true") == []
    @test chosen("a*x", "a", "m == n") == []                                          # not in the integrand at all
    # a whole name alone, and never a function's
    @test put_in("m*(x)^(m)+am+m(x)+m_1", :m, "n-1") == "(n-1)*(x)^((n-1))+am+m(x)+m_1"
end

@testset "the rules of bench H" begin
    @test length(PROBLEMS) == 641
    # every rule with an equation among its conditions, and no other
    @test Set(r.id for r in CHANGED) ==
          Set(first(split(p.name, ' ')) for p in PROBLEMS if occursin("==", only(r for r in RULES if r.id == first(split(p.name, ' '))).conditions))
    @test read(LISTED, String) == listing()
    sets = 0
    for r in CHANGED
        p, old = problem(r), source(r)
        params = p.args(nothing)[3]
        @test p.args(nothing)[1] == r.integrand != old.integrand
        @test choose_values(old) == Dict(k => params[k] for k in r.variables if k != :x)     # the values stay
        for (s, _) in r.eliminated
            @test !uses_parameter(s, r.integrand)
        end
        for vals in (params, p.params2, p.params3)
            vals === nothing && continue
            sets += 1
            @test satisfies(old.conditions, Dict{Symbol,Float64}(vals), old.variables)
            names = [:x; collect(keys(vals))]
            f, g = make_evaluator(r.integrand, names), make_evaluator(old.integrand, names)
            for x in (FPOINTS..., 0.57 + 0.125im)
                pt = Dict{Symbol,Any}(vals); pt[:x] = x
                @test f(pt) ≈ g(pt) rtol = 1e-12 nans = true
            end
        end
    end
    println("bench H: $(length(CHANGED)) integrands with an equation put in, $sets sets of values")
end
