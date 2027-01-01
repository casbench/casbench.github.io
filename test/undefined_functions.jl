# Integrands with undefined functions f(x), g(x) and their derivatives (bench F cases 607 to 609): what each system is
# given, and the check with two choices of functions. Until 2027-01-01 every system got an error of the harness. No
# system is started.
#
#   julia --project=envs/subprocess test/undefined_functions.jl
using Test
include(joinpath(@__DIR__, "..", "lib", "common.jl"))
using .BenchCommon
include(joinpath(@__DIR__, "..", "F_integration", "problems.jl"))

row(id) = only(r for r in SAMPLE if r.id == id)
@testset "translation" begin
    @test translate("f(x)*Derivative(2)(g)(x)", :sympy) == "f(x)*Derivative(g(x),(x,2))"
    @test translate("f(x)*Derivative(2)(g)(x)", :maxima) == "f(x)*'diff(g(x),x,2)"
    @test translate("f(x)*Derivative(2)(g)(x)", :sage) == "f(x)*diff(g(x),x,2)"
    @test translate("f(x)*Derivative(2)(g)(x)", :fricas) == "f(x)*D(g(x),x,2)"
    @test translate("f(x)*Derivative(2)(g)(x)", :giac) == "f(x)*diff(g(x),x,2)"
    # the letters stay parameters where they aren't functions, and the rest is translated as before
    @test translate("f*x+f(x)^2*arctan(g)", :sympy) == "f*x+f(x)**2*atan(g)"
    # a symbolic order only where the system has it
    @test translate("Derivative(1+m)(f)(x)", :sympy) == "Derivative(f(x),(x,1+m))"
    @test translate("Derivative(1+m)(f)(x)", :maxima) == "'diff(f(x),x,1+m)"
    for d in (:sage, :fricas, :giac)
        @test_throws "no derivative of a symbolic order" translate("Derivative(m)(f)(x)", d)
    end
    # no translation is an error that says so, never another integral
    for d in (:julia, :rssn), s in ("f(x)", "Derivative(1)(g)(x)")
        @test_throws "no translation" translate(s, d)
    end
    for s in ("f(2*x)", "Derivative(1)(h)(x)", "Derivative(1)(f)(x^2)", "Derivative(1)(f)", "Derivative(f)")
        @test_throws "unsupported function" translate(s, :sympy)
    end
    # a negative order: the lowest antiderivative is the undefined function
    @test translate("cos(a+b*x)*Derivative(-2)(f)(x)", :sympy) == "cos(a+b*x)*f(x)"
    @test translate("Derivative(-2)(f)(x)+f(x)*g(x)", :sympy) == "f(x)+Derivative(f(x),(x,2))*g(x)"
    @test_throws "unsupported function" translate("Derivative(-1)(f)(x)+Derivative(m)(f)(x)", :sympy)
end

@testset "which letters are parameters" begin
    s = row(609).integrand
    @test undefined_functions(s) == ["f", "g"] && symbolic_orders(s) == [:m]
    @test [k for k in (:a, :b, :f, :g, :m, :n) if uses_parameter(k, s)] == [:a, :b, :m]
    @test uses_parameter(:f, "f*x+f(x)") && !uses_parameter(:f, "a*f(x)")
    @test undefined_functions("f*x+erf(x)+csc(g)") == String[]
end

@testset "the functions put in and their derivatives" begin
    value(k, x, c) = real(make_evaluator("Derivative($k)(f)(x)", [:x, FUNCTIONS])(Dict(:x => x, FUNCTIONS => c)))
    for c in (1.0, 2.0), k in 0:3, x in (0.2, 0.7)
        @test (value(k, x + 1e-5, c) - value(k, x - 1e-5, c)) / 2e-5 ≈ value(k + 1, x, c) rtol = 1e-6
    end
    # what the systems are given is the same function
    for c in 1:2, f in ("f", "g")
        own = make_evaluator(stand_in(f, c, :sympy) |> s -> replace(s, "**" => "^"), [:x])
        check = make_evaluator("$f(x)", [:x, FUNCTIONS])
        @test own(Dict(:x => 0.3)) ≈ check(Dict(:x => 0.3, FUNCTIONS => c))
    end
end

# an answer as a function of the point and of the derivatives of f and g, as a system's EVAL gives it
struct FunctionAnswer
    F::Function
end
Base.string(::FunctionAnswer) = "answer"
function EVAL(a::FunctionAnswer, pt)
    d(f, k) = real(make_evaluator("Derivative($(Int(k)))($f)(x)", [:x, FUNCTIONS])(pt))
    a.F(pt, d)
end
verdict(id, F) = PROBLEMS[id].check(FunctionAnswer(F))
@testset "the check" begin
    root(p) = sqrt(p[:a] * p[:b])
    right = (p, d) -> atan(d("f", 0) * d("g", 0) * root(p) / p[:a]) / root(p)
    st, note = verdict(607, right)
    @test st == :verified_numeric && occursin("other functions for f and g", note)
    @test verdict(607, (p, d) -> atan(d("f", 0) * d("g", 0)) / root(p))[1] == :wrong
    @test verdict(607, (p, d) -> 0.0)[1] == :wrong
    # right for the first choice of functions alone
    @test verdict(607, (p, d) -> p[FUNCTIONS] == 1 ? right(p, d) : 2right(p, d))[1] == :wrong
    # without a value at the second choice: one choice isn't enough
    @test verdict(607, (p, d) -> p[FUNCTIONS] == 1 ? right(p, d) : NaN)[1] == :unverified
    # a symbolic order: whole numbers, another one in the second set
    power = (p, d) -> atan(d("g", 0)^3 * d("f", p[:m])^2 * root(p) / p[:a]) / root(p)
    @test verdict(609, power)[1] == :verified_numeric
    @test verdict(609, (p, d) -> p[:m] == 2 ? power(p, d) : 0.0)[1] == :wrong
    @test verdict(609, (p, d) -> atan(d("g", 0)^3 * d("f", 2)^2 * root(p) / p[:a]) / root(p))[1] == :wrong
end

@testset "rows of bench F" begin
    rows = [r.id for r in SAMPLE if !isempty(undefined_functions(r.integrand))]
    @test rows == [607, 608, 609]
    for id in rows
        p, p2 = row_params(row(id))
        @test p[FUNCTIONS] == 1 && p2[FUNCTIONS] == 2
        names = Symbol[:x; collect(keys(p))]
        fev = make_evaluator(row(id).integrand, names)
        @test enough_real_points(fev, p) && enough_real_points(fev, p2)
    end
    @test all(r -> !haskey(row_params(r)[1], FUNCTIONS), r for r in SAMPLE if !(r.id in rows))
end
