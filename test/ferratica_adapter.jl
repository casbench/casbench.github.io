# The Ferratica adapter (lib/adapters/ferratica.jl): the Maple-like text in the program's syntax, the
# JSON it prints, its values of printed answers, and a few integrals and algebra operations against the binary
# (FERRATICA, default `ferratica` on the PATH).
#
#   FERRATICA=/path/to/ferratica julia --project=envs/subprocess test/ferratica_adapter.jl
using Test
include(joinpath(@__DIR__, "..", "lib", "common.jl"))
using .BenchCommon
include(joinpath(@__DIR__, "..", "lib", "integration_check.jl"))
include(joinpath(@__DIR__, "..", "lib", "adapters", "ferratica.jl"))
BenchCommon.SECOND_PARAMS[] = FPARAMS2      # as the worker sets it for a case of bench F

@testset "the Maple-like text in the program's syntax" begin
    @test fer_text("arctan(x)/sqrt(3)") == "arctan(x)/sqrt(3)"
    @test fer_text("exp(1/2*I*arctan(a+b*x))*x^2") == "exp(1/2*i*arctan(a+b*x))*x^2"
    @test fer_text("(d+e*x)^m*Pi") == "(d+par_e*x)^m*pi"            # e, i and pi are constants of the program
    @test fer_text("i*x+e") == "par_i*x+par_e"
    @test fer_text("exp(x)+erf(x)") == "exp(x)+erf(x)"              # a function whose name starts with e is not renamed
    @test fer_text("LambertW(x)") == "lambert_w(x)"
end

@testset "the JSON the program prints" begin
    r = json("{\"input\":\"1/x\",\"status\":\"antiderivative\",\"answer\":\"log(x) \\u003c \\\"q\\\" Σ_{z}\",\"elapsed_seconds\":1.5e-3," *
             " \"values\":[{\"re\":\"1.0\",\"im\":\"-2.5e-01\"},{\"error\":\"a pole\"}], \"ok\": true, \"none\": null, \"empty\": []}")
    @test r["answer"] == "log(x) < \"q\" Σ_{z}"
    @test r["elapsed_seconds"] == 1.5e-3 && r["ok"] === true && r["none"] === nothing && isempty(r["empty"])
    @test r["values"][1]["im"] == "-2.5e-01" && r["values"][2]["error"] == "a pole"
    @test json("\"\\ud835\\udc65\"") == "𝑥"                                       # a surrogate pair
    @test_throws Exception json("{\"a\": 1} x")
    @test_throws Exception json("{\"a\" 1}")
end

@testset "the program's values of a printed answer" begin
    pt(x; kw...) = Any[("x", ComplexF64(x)); [(string(k), ComplexF64(v)) for (k, v) in kw]]
    # the program's e, i and pi are constants; the parameters e and i of the benches are par_e and par_i
    v = evalf("(1/2)*par_e*x^2 + i + e", "x", [pt(2.0; par_e = 0.7)])
    @test isapprox(v[1], 1.4 + 1im + exp(1))
    # an answer that starts with a minus sign is not read as a flag
    @test isapprox(evalf("-x^2", "x", [pt(3.0)])[1], -9.0)
    # the principal values of a root, a logarithm and a power at a negative real number
    @test isapprox(evalf("sqrt(-3) + log(-2) + (-4)^(1/2)", "x", [pt(0.2)])[1], sqrt(3) * im + log(2) + pi * im + 2im)
    # functions the check could not evaluate in plain Julia: at a complex point too
    v = evalf("Si(x) + Ei(x) + Ci(x) + li(x)", "x", [pt(2.0), pt(0.57 + 0.125im)])
    @test isapprox(v[1], 1.605412976802695 + 4.954234356001890 + 0.422980828774865 + 1.045163780117493; atol = 1e-12)
    @test v[2] !== nothing && abs(imag(v[2])) > 0
    @test isapprox(evalf("polylog(2, x)", "x", [pt(0.5)])[1], pi^2 / 12 - log(2)^2 / 2; atol = 1e-13)
    @test isapprox(evalf("Hypergeometric2F1(1, 1, 2, x)", "x", [pt(0.2)])[1], -log(0.8) / 0.2; atol = 1e-13)
    # Σ over the roots of z^2 - 1 of z*log(x + z) is log(x + 1) - log(x - 1)
    @test isapprox(evalf("Σ_{z: z^2 - 1 = 0} z*log(x + z)", "x", [pt(3.0)])[1], log(4.0) - log(2.0); atol = 1e-13)
    # a polynomial whose coefficients hold a parameter: the sum of log(x - z) over its roots is its logarithm at x,
    # here with 2*pi*i from the principal logarithms of two negative numbers (the roots are 0.43 and 8.07)
    @test isapprox(evalf("Σ_{z: z^2 - 5*a*z + 6 = 0} 1*log(x - z)", "x", [pt(0.3; a = 1.7)])[1], log(0.09 - 2.55 + 6) + 2pi * im; atol = 1e-13)
    # the program evaluates the sums it prints, c*log(v), and gives no value for another body
    @test evalf("Σ_{z: z^2 - 5*a*z + 6 = 0} z", "x", [pt(0.3; a = 1.7)]) == Any[nothing]
    # a point without a value leaves the other points theirs; an unbound symbol has no value
    v = evalf("1/(x - 1)", "x", [pt(1.0), pt(3.0)])
    @test v[1] === nothing && isapprox(v[2], 0.5)
    @test evalf("x + q", "x", [pt(1.0)]) == Any[nothing]
    @test isempty(evalf("x", "x", Any[]))
    # only the values at the check points are known
    a = FerAnswer("x^2", true, "", NaN, time_ns(), Dict{Any,ComplexF64}(point_key(2.0, FPARAMS) => 4.0))
    @test EVAL(a, merge(Dict{Symbol,Any}(FPARAMS), Dict(:x => 2.0))) == 4.0
    @test EVAL(a, merge(Dict{Symbol,Any}(FPARAMS), Dict(:x => 3.0))) === nothing
    @test EVAL(a, merge(Dict{Symbol,Any}(FPARAMS2), Dict(:x => 2.0))) === nothing         # never another set's value
    @test solved_text("x*log(x) - x")
    @test !solved_text("Non-elementary integral")
    @test !solved_text("Undecided: no elementary antiderivative found")
    @test !solved_text("Derivative(-1)(f)(x)")
    @test UNSOLVED(:integrate_text, FerAnswer("∫ exp(sin(x)) dx = Undecided: no elementary antiderivative found", false, "", NaN, time_ns(), Dict{Any,ComplexF64}()))
    @test !UNSOLVED(:integrate_text, FerAnswer("Si(x)"))
end

@testset "integrals against the binary" begin
    verified(f) = check_two_sets(INTEGRATE_TEXT(f, "x", FPARAMS), f, ""; params = FPARAMS, params2 = FPARAMS2,
                                 complex_point = complex_sample_enabled(f, FPARAMS) ? FCOMPLEX_POINT : nothing)[1] == :verified_numeric
    a = INTEGRATE_TEXT("1/(x^3+1)", "x", FPARAMS)
    @test a.solved && a.elapsed > 0 && a.answer_ns > 0
    @test length(a.values) == 40                 # six points and their stencil at each set of parameters, the complex stencil
    @test verified("1/(x^3+1)")
    # a parameter named e: sent as par_e in the integrand and in the points; values at both sets of parameters
    b = INTEGRATE_TEXT("(d+e*x)^2", "x", FPARAMS)
    @test occursin("par_e", b.text) && length(b.values) == 40
    @test verified("(d+e*x)^2")
    # a sum over the roots of a quintic
    c = INTEGRATE_TEXT("1/(x^5-x-1)", "x", FPARAMS)
    @test occursin("Σ_{", c.text)
    @test verified("1/(x^5-x-1)")
    # a sum over the ten roots of a polynomial with coefficients from 1 to 1e9 (bench F case 284)
    @test verified("1/(a+b*cos(x)^5)")
    # a sum over eight roots in four close pairs (bench F case 507)
    @test verified("1/(a+b*cosh(x)^8)")
    # answers with functions the check could not evaluate in plain Julia
    @test verified("ln(1-x)/x")                  # polylog
    @test verified("exp(x)/x")                   # Ei
    @test verified("sin(x)/x")                   # Si
    @test verified("cos(x^2)")                   # FresnelC
    @test verified("1/sqrt(1-x^4)")              # an elliptic integral
    # a verdict is unsolved, and its line is kept whole
    d = INTEGRATE_TEXT("exp(sin(x))", "x", FPARAMS)
    @test UNSOLVED(:integrate_text, d) && startswith(d.text, "∫ exp(sin(x)) dx = ") && isempty(d.values)
    @test unevaluated(d)
    # an integrand starting with a minus sign is not read as a flag of the command
    @test verified("-csc(e+f*x)^2")
    # input the program cannot read is an error of the case, with the program's message
    @test_throws ErrorException INTEGRATE_TEXT("x**2", "x", FPARAMS)
    @test occursin("unsupported function Zeta", try INTEGRATE_TEXT("Zeta(1,2,x)", "x", FPARAMS); "" catch err; sprint(showerror, err) end)
    @test occursin(r"revision [0-9a-f]{40}|version v\d+\.\d+\.\d+", VERSIONS()[1][2])
end

@testset "expressions built with Julia operators" begin
    x, y, e = VAR[:x], VAR[:y], VAR[:e]
    @test string((x + 1)^2 / y) == "(((x)+1)^2)/(y)"
    @test string(-x * 3 + 1 // 2) == "((-(x))*3)+(1/2)"
    @test string(asin(x) - log(e)) == "(arcsin(x))-(log(par_e))"     # the parameter e is not the constant
    @test arg(Inf) == "oo" && arg(-2) == "(-2)" && arg(2.0) == "2" && arg(0.25) == "0.25"
    @test_throws ErrorException arg(2e-7)                            # the program would read 2*e - 7
    @test matrix([[VAR[:a], 1], [1, VAR[:a]]]) == "[[a,1],[1,a]]"
end

@testset "algebra operations against the binary" begin
    x, y, a, b, t, s, k, n, u, v = (VAR[q] for q in (:x, :y, :a, :b, :t, :s, :k, :n, :u, :v))
    value(o, pt = Dict{Symbol,Float64}()) = EVAL(o, pt)
    pt = Dict(:x => 0.37, :y => -1.21, :a => 1.7, :b => -0.6, :s => 1.9, :t => 0.45, :n => 3.0)
    o = OPS[:expand]((x + y)^5)
    @test NTERMS(o) == 6 && isapprox(value(o, pt), (0.37 - 1.21)^5) && o.elapsed >= 0 && !UNSOLVED(:expand, o)
    unit, fs = OPS[:factor](x^6 - y^6)
    @test length(fs) == 4 && isapprox(value(unit, pt) * prod(value(g, pt)^m for (g, m) in fs), 0.37^6 - 1.21^6)
    # an antiderivative of bench B is evaluated on demand, at any point
    F = OPS[:integrate](x * exp(x), x)
    @test isapprox((value(F, Dict(:x => 0.31001)) - value(F, Dict(:x => 0.30999))) / 2e-5, 0.31 * exp(0.31); rtol = 1e-6)
    @test UNSOLVED(:integrate, OPS[:integrate](exp(sin(x)), x))
    @test string(OPS[:simplify](sin(x)^2 + cos(x)^2)) == "1"
    @test string(OPS[:assume_simplify](sqrt(x^2), x)) == "x"
    @test string(OPS[:trigsimp](sin(2x) - 2sin(x) * cos(x))) == "0"
    # a general solution is valued at its integer parameter 0, and at the value a check gives the parameter
    sols = OPS[:solve](cos(x), 1 // 2, x)
    @test any(o -> isapprox(value(o), pi / 3), sols) && all(IS_EXACT, sols) && sols[1].free == ["n"]
    @test any(o -> isapprox(value(o, Dict(:n => 1.0)), 2pi + pi / 3), sols)
    ue, ve, param = OPS[:diophantine](21u + 28v, 7, u, v, k)
    @test all(kk -> 21 * value(ue, Dict(Symbol(param) => kk)) + 28 * value(ve, Dict(Symbol(param) => kk)) == 7, (0.0, 1.0, -3.0))
    @test isapprox(value(OPS[:laplace](exp(-2t) * sin(3t), t, s), pt), 3 / (1.9^2 + 4 * 1.9 + 13))
    @test isapprox(value(OPS[:ilaplace](1 / (s^2 + 1), s, t), pt), sin(0.45))
    o = OPS[:partfrac](x / (x^2 - 1), x)
    @test NTERMS(o) == 2 && isapprox(value(o, pt), 0.37 / (0.37^2 - 1))
    @test value(OPS[:limit](sin(x) / x, x, 0)) == 1
    @test isapprox(value(OPS[:limit]((1 + 1 / x)^x, x, Inf)), exp(1))
    @test abs(value(OPS[:series](exp(x), x, 6), Dict(:x => 0.25)) - exp(0.25)) < 3.5e-8
    @test isapprox(value(OPS[:sum](k^2, k, 1, n), pt), 14.0)
    @test isapprox(value(OPS[:gcd]((x^2 - 1) * (x + 2), (x + 1) * (x + 2)^2), pt), 1.37 * 2.37)
    @test isapprox(value(OPS[:resultant](x^2 + a * x + 1, x^2 + b * x + 1, x), pt), 2.3^2)
    @test isapprox(value(OPS[:discriminant](a * x^2 + b * x + 1, x), pt), 0.36 - 4 * 1.7)
    G = OPS[:groebner]([x^2 + y^2 - 2, x - y], [x, y])
    @test length(G) == 2 && all(g -> abs(value(g, Dict(:x => 1.0, :y => 1.0))) < 1e-12, G)
    @test isapprox(value(OPS[:det]([[a, b], [1, x]]), pt), 1.7 * 0.37 + 0.6)
    @test sort([real(value(o, pt)) for o in OPS[:eigenvals]([[a, 1], [1, a]])]) ≈ [0.7, 2.7]
    o = OPS[:cfactor](x^2 + 1)
    @test occursin("i", string(o)) && NFACTORS(o) == 2 && isapprox(value(o, Dict(:x => -1.53 + 0.8im)), (-1.53 + 0.8im)^2 + 1)
    @test OPS[:ifactor](big(360)) == [big(2) => 3, big(3) => 2, big(5) => 1]
    # a semiprime with two 30-digit factors (bench D)
    @test prod(p^m for (p, m) in OPS[:ifactor](big"632459103267572196107100983820469021721602147490918660274601")) ==
          big"632459103267572196107100983820469021721602147490918660274601"
    @test isapprox(value(OPS[:ztrans](n, n, VAR[:z]), Dict(:z => 2.5)), 2.5 / 1.5^2)
    @test isapprox(value(OPS[:desolve_ivp]("y'", yy -> -2 * yy, "y", t, 1), pt), exp(-0.9))
    msg = try OPS[:ztrans](1 / (n + 1), n, VAR[:z]); "" catch err; sprint(showerror, err) end
    @test declined_error(msg)
    # a problem the program declines is unsolved, with its message; the absent operations are declared
    msg = try OPS[:sum](1 / k, k, 1, n); "" catch err; sprint(showerror, err) end
    @test declined_error(msg) && occursin("Gosper", msg)
end

@testset "text operations of bench I against the binary" begin
    o = EXPAND_TEXT("(x+y+z+w)^8")
    @test NTERMS(o) == 165 && isapprox(EVAL(o, Dict(:x => 0.37, :y => 0.83, :z => 1.21, :w => 0.61)), 3.02^8)
    o = EXPAND_DIFF_TEXT("(x^2+y)^3", "x")
    @test isapprox(EVAL(o, Dict(:x => 1.1, :y => 0.7)), 6 * 1.1 * (1.21 + 0.7)^2)
    @test abs(EVAL(SERIES_TEXT("sin(cos(1+x))", "x", 0, 15), Dict(:x => 0.05)) - sin(cos(1.05))) < 1e-12
    @test isapprox(EVAL(SUBS_TEXT("(a*x)+e", ["a" => "2*sin(b)"]), Dict(:x => 0.5, :b => 1.3, :e => 0.7)), sin(1.3) + 0.7)
    @test isapprox(EVAL_TEXT("(x*sin(y))-e", Dict("x" => 0.37, "y" => 0.83, "e" => 0.7)), 0.37 * sin(0.83) - 0.7)
    # the derivative of a power with a symbolic exponent
    o = EXPAND_DIFF_TEXT("(x^y+z^x)^2", "x")
    f(x) = (x^0.7 + 1.3^x)^2
    @test isapprox(EVAL(o, Dict(:x => 1.1, :y => 0.7, :z => 1.3)), (f(1.1 + 1e-6) - f(1.1 - 1e-6)) / 2e-6; rtol = 1e-6)
    # an expression longer than one argument of a command line may be is passed in a file
    o = EXPAND_TEXT("x+"^70000 * "1")
    @test string(o) == "70000*x + 1" && EVAL(o, Dict(:x => 0.5)) == 35001
    long = "(" * "x*sin(y)+"^20000 * "e)"
    @test isapprox(EVAL_TEXT(long, Dict("x" => 0.37, "y" => 0.83, "e" => 0.7)), 20000 * 0.37 * sin(0.83) + 0.7)
    @test isapprox(EVAL(SUBS_TEXT(long, ["x" => "2*sin(b)"]), Dict(:y => 0.83, :b => 1.3, :e => 0.7)), 40000 * sin(1.3) * sin(0.83) + 0.7)
    # the compiled function: one value per point, and the time of the calls
    c = CODEGEN_TEXT("(x*sin(y))-e", ["x", "y", "e"], [[0.37, 0.83, 0.7], [1.0, 0.0, 2.0]])
    @test c.values ≈ [0.37 * sin(0.83) - 0.7, -2.0] && c.elapsed >= 0 && occursin("2 calls", string(c))
end

@testset "Gröbner bases of bench G against the binary" begin
    include(joinpath(@__DIR__, "..", "G_groebner", "problems.jl"))
    for name in ("katsura5 over Q", "katsura5 over GF(p)", "cyclic5 over Q", "henrion5 over GF(p)", "chandran5 over Q")
        pr = PROBLEMS[findfirst(p -> p.name == name, PROBLEMS)]
        b = OPS[:groebner](pr.args(VAR)...)
        @test b isa FerBasis && b.elapsed >= 0 && !UNSOLVED(:groebner, b)
        @test pr.check(b)[1] === :verified
    end
    # one thread, as every system: the program runs with GOMAXPROCS=1
    @test "GOMAXPROCS=1" in ferratica_cmd(["--version"]).env
    # a basis that is not one of the ideal is not verified
    pr = PROBLEMS[findfirst(p -> p.name == "cyclic4 over Q", PROBLEMS)]
    @test pr.check(FerBasis(["z1 + z2", "z3^2 - 1"], 0.0))[1] !== :verified
    @test UNSOLVED(:groebner, FerBasis(String[], 0.0))
end
