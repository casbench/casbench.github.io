# An integral returned unevaluated is unsolved whether the adapter judges the answer object or the text the worker
# receives first (notify_answer): the provisional record of an interrupted case is written from the text. Before
# 2026-12-05 only the object was judged, and 46 bench H cases of Compute Engine stayed "unverified" after 51bb8e1.
# No system process is started.
#
#   julia --project=envs/subprocess test/answer_text_unsolved.jl computeengine|maxima|fricas|sage
using Test
include(joinpath(@__DIR__, "..", "lib", "common.jl"))
using .BenchCommon
system = only(ARGS)
if system == "sage"
    const SAGE_ALGORITHM = "giac"
end
include(joinpath(@__DIR__, "..", "lib", "adapters", system * ".jl"))
unevaluated_text = Dict("computeengine" => raw"\int\!\frac{1}{a+b\cosh(x)^8}\, \mathrm{d}x",
                        "maxima" => "'integrate(1/log(x),x)", "fricas" => "integral(1/log(x),x)",
                        "sage" => "integrate(1/log(x), x)")[system]
closed_text = Dict("computeengine" => raw"\frac{x^{3}}{3}", "maxima" => "x^3/3", "fricas" => "1/3*x^3",
                   "sage" => "1/3*x^3")[system]
@testset "an unevaluated integral given as text is unsolved: $system" begin
    @test UNSOLVED(:integrate_text, unevaluated_text)
    @test !UNSOLVED(:integrate_text, closed_text)
end
