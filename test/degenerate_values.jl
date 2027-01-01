# The fixed parameter values of bench F are no degenerate point of a row: no sine, cosine, tangent, ... of parameters alone
# is at a multiple of Pi/2, and no expression in parameters alone vanishes. Row 99 was at one until 2027-01-01 (k = 2,
# n = 1.5 give the angle -2*Pi): the source's own antiderivative divides by 0 there, and no system's answer could be
# verified. No system is started.
#
#   julia --project=envs/subprocess test/degenerate_values.jl
using Test
include(joinpath(@__DIR__, "..", "lib", "common.jl"))
using .BenchCommon
include(joinpath(@__DIR__, "..", "F_integration", "problems.jl"))

const PARAMETERS = Set(keys(FPARAMS))
has(ex, test) = ex isa Symbol ? test(ex) : ex isa Expr && any(a -> has(a, test), ex.args[2:end])
subexpressions(ex, out = Any[]) = (ex isa Expr && (push!(out, ex); foreach(a -> subexpressions(a, out), ex.args)); out)
# the expressions in the parameters alone that are degenerate at these values
function degenerate(integrand, params)
    names = collect(keys(params))
    bad = String[]
    for ex in subexpressions(Meta.parse(translate(integrand, :check)))
        ex.head === :call && !has(ex, ==(:x)) && has(ex, in(PARAMETERS)) || continue
        f = Core.eval(Mapleish.Fns, Expr(:->, Expr(:tuple, names...), ex))
        v = try abs(Base.invokelatest(f, (ComplexF64(params[k]) for k in names)...)) catch; continue end
        trig = ex.args[1] in (:sin, :cos, :tan, :cot, :sec, :csc)
        (v < 1e-9 || trig && (abs(v - 1) < 1e-9 || v > 1e9)) && push!(bad, string(ex))
    end
    bad
end

@testset "parameter values" begin
    @test !isempty(degenerate(SAMPLE[99].integrand, FPARAMS))                 # the values every other row has
    for r in SAMPLE, params in row_params(r)
        bad = degenerate(r.integrand, params)
        r.id == 120 && continue                                     # (2+2*b)-2*(1+b), which is 0 for every b
        isempty(bad) || println("row $(r.id): ", bad)
        @test isempty(bad)
    end
    # the source's antiderivative is an antiderivative at the values of row 99
    params, params2 = row_params(SAMPLE[99])
    reference(p) = make_evaluator(replace(SAMPLE[99].reference, r"cot(\((?:[^()]|\([^()]*\))*\))" => s"(1/tan\1)",
                                          r"csc(\((?:[^()]|\([^()]*\))*\))" => s"(1/sin\1)"), [:x; collect(keys(p))])
    for p in (params, params2), x in FPOINTS
        F = reference(p)
        fev = make_evaluator(SAMPLE[99].integrand, [:x; collect(keys(p))])
        at(x) = merge(p, Dict(:x => x))
        @test (F(at(x + 1e-5)) - F(at(x - 1e-5))) / 2e-5 ≈ fev(at(x)) rtol = 1e-6
    end
end
