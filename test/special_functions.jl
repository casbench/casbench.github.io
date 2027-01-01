# The special functions of the system-neutral check (lib/special_functions.jl). Until they existed, sixteen integrands of
# bench F (613 to 615 Fresnel, 618 to 624 Ei, Si, Ci, Shi, Chi, 631 to 633 polylog, 634 to 636 LambertW) had no value at any
# point, so that no answer of any system could be verified. Two parts:
# - every value against 30-digit references written by tools/special_reference.py (mpmath), on both sides of the cuts, on
#   them, and in the four quadrants;
# - the integrands of bench F: each has a value at enough check points, and the antiderivative of the source file, where
#   it is evaluable in plain Julia, passes the check of the bench, while a wrong one fails. No system is started.
#
#   julia --project=envs/subprocess test/special_functions.jl
using Test
include(joinpath(@__DIR__, "..", "lib", "common.jl"))
using .BenchCommon
include(joinpath(@__DIR__, "..", "F_integration", "problems.jl"))

struct NeutralAnswer
    text::String
    F::Function
end
Base.string(a::NeutralAnswer) = a.text
EVAL(a::NeutralAnswer, pt) = a.F(pt)
neutral(s) = NeutralAnswer(s, make_evaluator(s, FNAMES))

function call(name)
    m = match(r"^polylog(\d+)$", name)
    m === nothing ? "$name(x)" : "polylog($(m[1]),x)"
end

@testset "values against mpmath" begin
    worst = Dict{String,Float64}()
    evaluators = Dict{String,Any}()
    for line in eachline(joinpath(@__DIR__, "special_functions.tsv"))
        (startswith(line, "#") || startswith(line, "function\t")) && continue
        name, a, b, re, im_ = split(line, '\t')
        z = complex(parse(Float64, a), parse(Float64, b))
        v = complex(parse(Float64, re), parse(Float64, im_))
        f = get!(() -> make_evaluator(call(name), [:x]), evaluators, String(name))
        got = f(Dict(:x => z))
        err = abs(got - v) / max(abs(v), 1e-3)
        worst[name] = max(get(worst, name, 0.0), isnan(err) ? Inf : err)
        err <= 1e-11 || @info "off" name z got v
        @test err <= 1e-11
        # a negative zero imaginary part is not another side of the cut
        b == "0" && @test f(Dict(:x => complex(real(z), -0.0))) ≈ got rtol = 1e-14
    end
    @test length(worst) == 15
    @info "largest error, relative (absolute below 1e-3)" worst
end

@testset "orders" begin
    @test_throws ErrorException Mapleish.Fns.polylog(1.5, 0.3)
    @test_throws ErrorException Mapleish.Fns.polylog(-1, 0.3)
    @test Mapleish.Fns.polylog(2.0 + 0im, 0.3) == Mapleish.Fns.polylog(2, 0.3)
end

const AFFECTED = [613:615; 618:624; 631:636]
@testset "integrands of bench F" begin
    for i in AFFECTED
        f = make_evaluator(SAMPLE[i].integrand, FNAMES)
        for params in (FPARAMS, FPARAMS2)
            values = map(FPOINTS) do x0
                pt = Dict{Symbol,Float64}(params); pt[:x] = x0
                f(pt)
            end
            @test all(isfinite, values)
        end
    end
    for i in AFFECTED
        r = SAMPLE[i]
        occursin(r"hypergeom|Unintegrable|CannotIntegrate"i, r.reference) && continue
        answer = neutral(r.reference)
        status, note = PROBLEMS[i].check(answer)
        i == 632 && @test occursin("further points used", note)      # log(1 - 2.3 x) is real at three of the six points only
        @test status == :verified_numeric
        status == :verified_numeric || @info "case $i" status note
        @test PROBLEMS[i].check(neutral("(" * r.reference * ")+x/10"))[1] == :wrong
    end
end
